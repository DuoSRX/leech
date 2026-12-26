#!/usr/bin/env python3
"""Deterministic local loopback BitTorrent benchmark suite.

Measures Transfuse (Blood) vs rqbit (Rust) vs aria2c (C++) vs Transmission (C++)
against identical in-memory mmap BEP 3/6/10 C seeders over 127.0.0.1:
  - 512 MiB payload (1 MiB pieces) x 4 seeders (3-run median)
  - 128 MiB payload (256 KiB pieces) x 1 seeder (3-run median)

Records BOTH:
  - Wire MiB/s & Wire Time (ms): first block request -> last piece delivered
    measured directly inside the local C seeders (cancels startup/rechoke idle).
  - Wall Time (s), CPU s/GiB, and Peak RSS (MiB) via macOS `/usr/bin/time -l`.
  - Independent full SHA-256 verification of every downloaded payload.
"""
import argparse
import hashlib
import http.server
import json
import os
import random
import re
import shutil
import signal
import socket
import statistics
import struct
import subprocess
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SEEDER_SRC = ROOT / "bench/local_seeder.c"
SEEDER_BIN = Path("/tmp/transfuse_local_seeder")
CACHE_DIR = Path("/tmp/transfuse_bench_cache")
TRANSFUSE_BIN = ROOT / ".build/Transfuse"


def bencode(v) -> bytes:
    if isinstance(v, int):
        return f"i{v}e".encode("ascii")
    if isinstance(v, bytes):
        return f"{len(v)}:".encode("ascii") + v
    if isinstance(v, list):
        return b"l" + b"".join(bencode(x) for x in v) + b"e"
    if isinstance(v, dict):
        return b"d" + b"".join(bencode(k) + bencode(v[k]) for k in sorted(v.keys())) + b"e"
    raise TypeError(type(v))


def detect_non_loopback_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 80))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
    except OSError:
        pass
    return "127.0.0.1"


def free_port(bind_ip: str = "127.0.0.1") -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind((bind_ip, 0))
        return s.getsockname()[1]


def ensure_seeder_built():
    if not SEEDER_BIN.exists() or SEEDER_BIN.stat().st_mtime < SEEDER_SRC.stat().st_mtime:
        subprocess.run(
            ["cc", "-O3", "-Wall", "-Wextra", "-pthread", str(SEEDER_SRC), "-o", str(SEEDER_BIN)],
            check=True,
        )


def ensure_payload(name: str, size_mib: int, piece_kib: int):
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    payload_path = CACHE_DIR / f"{name}.bin"
    meta_path = CACHE_DIR / f"{name}.meta.json"
    size_bytes = size_mib * 1024 * 1024
    piece_len = piece_kib * 1024

    if payload_path.exists() and payload_path.stat().st_size == size_bytes and meta_path.exists():
        meta = json.loads(meta_path.read_text())
        if meta.get("piece_len") == piece_len and meta.get("size_bytes") == size_bytes:
            return payload_path, meta

    print(f"Generating {size_mib} MiB deterministic payload ({payload_path})...", flush=True)
    # Fast deterministic non-zero block pattern (1 MiB chunk with counter variation).
    rng = random.Random(0x7FA5F05E ^ size_mib)
    base_chunk = bytearray(rng.randbytes(1024 * 1024))
    sha256 = hashlib.sha256()
    pieces = bytearray()
    piece_buf = bytearray()

    with open(payload_path, "wb") as f:
        for i in range(size_mib):
            # Vary first 8 bytes per MiB so every piece has a distinct SHA-1 hash.
            struct.pack_into(">Q", base_chunk, 0, i * 0x9E3779B97F4A7C15 & 0xFFFFFFFFFFFFFFFF)
            f.write(base_chunk)
            sha256.update(base_chunk)
            # Hash piece_len chunks
            for off in range(0, len(base_chunk), piece_len):
                pieces.extend(hashlib.sha1(base_chunk[off : off + piece_len]).digest())

    info_dict = {
        b"length": size_bytes,
        b"name": f"{name}.bin".encode("utf-8"),
        b"piece length": piece_len,
        b"pieces": bytes(pieces),
    }
    info_bytes = bencode(info_dict)
    info_hash_hex = hashlib.sha1(info_bytes).hexdigest()
    meta = {
        "name": f"{name}.bin",
        "size_bytes": size_bytes,
        "piece_len": piece_len,
        "info_hash_hex": info_hash_hex,
        "sha256": sha256.hexdigest(),
        "info_bencode_hex": info_bytes.hex(),
    }
    meta_path.write_text(json.dumps(meta))
    return payload_path, meta


def write_torrent(dst: Path, meta: dict, tracker_url: str):
    info_bytes = bytes.fromhex(meta["info_bencode_hex"])
    # Wrap raw info dict without re-encoding info so info_hash is byte-identical.
    ann = bencode(tracker_url.encode("utf-8"))
    raw = b"d8:announce" + ann + b"4:info" + info_bytes + b"e"
    dst.write_bytes(raw)


class LocalTracker:
    """Minimal compact IPv4 HTTP tracker serving only the local seeder ports."""

    def __init__(self, seeder_ports: list[int], peer_ip: str = "127.0.0.1"):
        self.port = free_port("127.0.0.1")
        compact = b"".join(socket.inet_aton(peer_ip) + struct.pack(">H", p) for p in seeder_ports)
        body = bencode({b"interval": 60, b"complete": len(seeder_ports), b"incomplete": 0, b"peers": compact})

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, fmt, *args):
                pass

        self.srv = http.server.ThreadingHTTPServer(("127.0.0.1", self.port), Handler)
        self.thread = threading.Thread(target=self.srv.serve_forever, daemon=True)

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.port}/announce"

    def start(self):
        self.thread.start()

    def stop(self):
        self.srv.shutdown()
        self.srv.server_close()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(4 * 1024 * 1024)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def parse_rusage(stderr_text: str):
    rss_mib = 0.0
    m = re.search(r"(\d+)\s+maximum resident set size", stderr_text)
    if m:
        rss_mib = int(m.group(1)) / (1024.0 * 1024.0)
    cpu_s = 0.0
    m2 = re.search(r"([\d.]+)\s+user\s+([\d.]+)\s+sys", stderr_text)
    if m2:
        cpu_s = float(m2.group(1)) + float(m2.group(2))
    return rss_mib, cpu_s


def run_one(client: str, payload_path: Path, meta: dict, num_seeders: int, timeout_s: int = 60):
    # Transmission refuses 127.0.0.1 peers; binding to the host's local interface
    # IPv4 stays inside the macOS kernel loopback route while allowing all 4 clients.
    peer_ip = detect_non_loopback_ip() if client == "transmission" else "127.0.0.1"
    seeder_ports = [free_port(peer_ip) for _ in range(num_seeders)]
    seeders = []
    for idx, port in enumerate(seeder_ports):
        p = subprocess.Popen(
            [str(SEEDER_BIN), str(payload_path), meta["info_hash_hex"], str(meta["piece_len"]), str(port), str(idx), peer_ip],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        # Wait for READY
        line = p.stderr.readline()
        if not line.startswith("READY"):
            raise RuntimeError(f"seeder failed to start: {line}")
        seeders.append(p)

    tracker = LocalTracker(seeder_ports, peer_ip=peer_ip)
    tracker.start()
    work_dir = Path(tempfile.mkdtemp(prefix=f"lbench_{client}_"))
    tor_path = work_dir / "payload.torrent"
    out_dir = work_dir / "out"
    out_dir.mkdir()
    write_torrent(tor_path, meta, tracker.url)

    try:
        listen_port = free_port()
        if client == "transfuse":
            cmd = [
                "/usr/bin/time", "-l",
                str(TRANSFUSE_BIN), "--download", str(tor_path),
                "--out", str(out_dir), "--peer-port", str(listen_port),
                "--timeout", str(timeout_s),
            ]
            for sp in seeder_ports:
                cmd.extend(["--peer", f"127.0.0.1:{sp}"])
            t0 = time.monotonic()
            proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, timeout=timeout_s + 10)
            wall_s = time.monotonic() - t0
            rc = proc.returncode
            stderr_text = proc.stderr
        elif client == "rqbit":
            peers_arg = ",".join(f"127.0.0.1:{sp}" for sp in seeder_ports)
            cmd = [
                "/usr/bin/time", "-l",
                "rqbit", "--disable-dht", "--disable-dht-persistence",
                "download", "--exit-on-finish", "--initial-peers", peers_arg,
                "-o", str(out_dir), str(tor_path),
            ]
            t0 = time.monotonic()
            proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, timeout=timeout_s + 10)
            wall_s = time.monotonic() - t0
            rc = proc.returncode
            stderr_text = proc.stderr
        elif client == "aria2c":
            cmd = [
                "/usr/bin/time", "-l",
                "aria2c", "--seed-time=0", "--enable-dht=false", "--enable-dht6=false",
                "--bt-enable-lpd=false", "--enable-peer-exchange=false",
                "--bt-max-peers=64", "--bt-request-peer-speed-limit=0",
                "--file-allocation=none", f"--listen-port={listen_port}",
                "-d", str(out_dir), str(tor_path),
            ]
            t0 = time.monotonic()
            proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, timeout=timeout_s + 10)
            wall_s = time.monotonic() - t0
            rc = proc.returncode
            stderr_text = proc.stderr
        elif client == "transmission":
            done_file = work_dir / "DONE"
            done_sh = work_dir / "done.sh"
            done_sh.write_text(f"#!/bin/sh\ntouch '{done_file}'\n")
            done_sh.chmod(0o755)
            cfg_dir = work_dir / "tr_cfg"
            cfg_dir.mkdir()
            (cfg_dir / "settings.json").write_text(json.dumps({
                "utp-enabled": False,
                "encryption": 0,
                "dht-enabled": False,
                "lpd-enabled": False,
                "pex-enabled": False,
            }))
            cmd = [
                "/usr/bin/time", "-l",
                "transmission-cli", "-g", str(cfg_dir), "-w", str(out_dir),
                "-p", str(listen_port), "-f", str(done_sh),
                "-u", "0", "-D", str(tor_path),
            ]
            t0 = time.monotonic()
            proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
            deadline = t0 + timeout_s
            finished = False
            while time.monotonic() < deadline:
                if done_file.exists():
                    finished = True
                    break
                if proc.poll() is not None:
                    break
                time.sleep(0.02)
            wall_s = time.monotonic() - t0
            subprocess.run(["pkill", "-INT", "-P", str(proc.pid)], check=False)
            try:
                _, stderr_text = proc.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                _, stderr_text = proc.communicate()
            rc = 0 if finished else 1
        else:
            raise ValueError(client)

        # Collect wire timings from seeders.
        first_ns = None
        last_ns = None
        total_sent = 0
        for sp in seeders:
            sp.terminate()
            out, _ = sp.communicate(timeout=5)
            for line in out.strip().splitlines():
                if line.startswith("{"):
                    st = json.loads(line)
                    total_sent += st["bytes_sent"]
                    if st["first_req_ns"] > 0:
                        first_ns = st["first_req_ns"] if first_ns is None else min(first_ns, st["first_req_ns"])
                    if st["last_send_ns"] > 0:
                        last_ns = st["last_send_ns"] if last_ns is None else max(last_ns, st["last_send_ns"])

        out_file = out_dir / meta["name"]
        ok = rc == 0 and out_file.exists() and sha256_file(out_file) == meta["sha256"]
        rss_mib, cpu_s = parse_rusage(stderr_text)
        size_mib = meta["size_bytes"] / (1024.0 * 1024.0)
        size_gib = meta["size_bytes"] / (1024.0 * 1024.0 * 1024.0)
        wire_ms = (last_ns - first_ns) / 1e6 if (first_ns and last_ns and last_ns > first_ns) else wall_s * 1000.0
        wire_mib_s = size_mib / (wire_ms / 1000.0) if wire_ms > 0 else 0.0
        wall_mib_s = size_mib / wall_s if wall_s > 0 else 0.0
        cpu_s_per_gib = cpu_s / size_gib if size_gib > 0 else 0.0

        return {
            "ok": ok,
            "wire_ms": round(wire_ms, 1),
            "wire_mib_s": round(wire_mib_s, 1),
            "wall_s": round(wall_s, 3),
            "wall_mib_s": round(wall_mib_s, 1),
            "cpu_s": round(cpu_s, 3),
            "cpu_s_per_gib": round(cpu_s_per_gib, 2),
            "rss_mib": round(rss_mib, 1),
            "bytes_sent": total_sent,
        }
    finally:
        for sp in seeders:
            if sp.poll() is None:
                sp.kill()
                sp.wait()
        tracker.stop()
        shutil.rmtree(work_dir, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--clients", default="transfuse,rqbit,aria2c,transmission")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--only", choices=["all", "512x4", "128x1"], default="all")
    ap.add_argument("--json-out", default="")
    args = ap.parse_args()

    ensure_seeder_built()
    clients = [c.strip() for c in args.clients.split(",") if c.strip()]
    workloads = []
    if args.only in ("all", "512x4"):
        workloads.append(("512 MiB x 4 seeders", "bench512", 512, 1024, 4))
    if args.only in ("all", "128x1"):
        workloads.append(("128 MiB x 1 seeder", "bench128", 128, 256, 1))

    report = {}
    for label, name, size_mib, piece_kib, nseed in workloads:
        payload_path, meta = ensure_payload(name, size_mib, piece_kib)
        print(f"\n=== {label} (piece={piece_kib} KiB, {args.rounds} rounds, SHA-256 verified) ===", flush=True)
        per_client = {c: [] for c in clients}
        for r in range(args.rounds):
            order = clients[r % len(clients) :] + clients[: r % len(clients)]
            print(f"  Round {r+1} order={order}", flush=True)
            for c in order:
                res = run_one(c, payload_path, meta, nseed)
                per_client[c].append(res)
                print(
                    f"    [{c:12s}] ok={res['ok']} wire={res['wire_mib_s']:7.1f} MiB/s ({res['wire_ms']:6.1f} ms) "
                    f"wall={res['wall_s']:5.2f}s ({res['wall_mib_s']:6.1f} MiB/s) "
                    f"cpu={res['cpu_s_per_gib']:4.2f} s/GiB rss={res['rss_mib']:5.1f} MiB",
                    flush=True,
                )
        summary = {}
        print(f"  --- MEDIAN ({label}) ---")
        for c in clients:
            oks = [x for x in per_client[c] if x["ok"]]
            if not oks:
                summary[c] = {"ok_runs": 0}
                print(f"    {c:12s}: FAILED (0/{args.rounds})")
                continue
            s = {
                "ok_runs": len(oks),
                "total_runs": args.rounds,
                "wire_mib_s": round(statistics.median(x["wire_mib_s"] for x in oks), 1),
                "wire_ms": round(statistics.median(x["wire_ms"] for x in oks), 1),
                "wall_s": round(statistics.median(x["wall_s"] for x in oks), 3),
                "wall_mib_s": round(statistics.median(x["wall_mib_s"] for x in oks), 1),
                "cpu_s_per_gib": round(statistics.median(x["cpu_s_per_gib"] for x in oks), 2),
                "rss_mib": round(statistics.median(x["rss_mib"] for x in oks), 1),
                "runs": per_client[c],
            }
            summary[c] = s
            print(
                f"    {c:12s}: wire={s['wire_mib_s']:7.1f} MiB/s ({s['wire_ms']:6.1f} ms) | "
                f"wall={s['wall_s']:5.2f}s ({s['wall_mib_s']:6.1f} MiB/s) | "
                f"cpu={s['cpu_s_per_gib']:4.2f} s/GiB | rss={s['rss_mib']:5.1f} MiB"
            )
        report[label] = summary

    if args.json_out:
        Path(args.json_out).write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
