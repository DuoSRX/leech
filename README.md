<p align="center">
  <img src="assets/icon.svg" width="68" height="68" alt="Leech icon">
</p>

<h1 align="center">Leech</h1>

<p align="center">
  <strong>Zero-<code>unsafe</code>, zero-GC BitTorrent desktop client, headless daemon, and 1.3&nbsp;MiB WebAssembly seedbox deck written in <a href="https://blood-lang.org">Blood</a>.</strong><br>
  Model-checked protocol state machine · Native Metal dark-vascular telemetry UI · One pure codebase across desktop and browser.
</p>

<p align="center">
  <a href="#why-leech">Why Leech</a> ·
  <a href="#visual-tour">Visual tour</a> ·
  <a href="#benchmarks">Benchmarks</a> ·
  <a href="#verification--security">Verification</a> ·
  <a href="#quick-start--usage">Quick start</a> ·
  <a href="#workspace-architecture">Architecture</a> ·
  <a href="#current-status--roadmap-v01">Roadmap</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/swarm.webp">
    <img src="docs/preview.webp" alt="Leech dark-vascular deck touring the pulsing peer-swarm visualizer, dual-axis ECG throughput waveform, SHA-1/SHA-256 verifying piece matrix, selective file priorities, Donor flow preset, Remote Seedbox hel1 100% cyan seeding ring, and Add Magnet modal." width="1120">
  </picture><br>
  <sub>12-second showcase rendered directly at 24&nbsp;fps from Blood’s headless Metal renderer (<code>./leech --record-demo</code>) · <a href="docs/leech-demo.mp4">full 1440×900 H.264 video (980&nbsp;KB)</a> · <a href="docs/swarm.webp">still image</a>.</sub>
</p>

---

## Why Leech

- **Zero `unsafe`, zero GC, 4.6 MiB native executable:** Written end-to-end in **Blood `0.0.19`** using value-semantic ownership, explicit effect capabilities (`needs { Net, Fs, Clock, Poll, Dns, Random, Tasks }`), and structured concurrency. A single `4.6 MiB` macOS `arm64` binary ships the interactive desktop GUI, swarm engine, authenticated HTTP/WebSocket daemon, headless CLI downloader, and offscreen GPU frame renderer.
- **One pure UI across Metal desktop and 1.3 MiB browser Wasm:** `crates/leech_ui` has zero I/O capabilities and zero FFI of its own. It drives the native desktop window and compiles directly to `wasm32-unknown-unknown` (`web/leech.wasm`: **1.3 MiB**, **0 host imports**, 19 exports) so a headless NAS or VPS daemon serves the exact same interactive deck in any browser—while the desktop app hot-switches between **Local Mac** and **Remote Seedbox** over the shared `UiSnapshot` / `UiCommand` JSON wire contract.
- **Model-checked BitTorrent stack:** Canonical bencode, `.torrent` v1 / BEP 52 v2 / hybrid metainfo, magnet links, TCP + BEP 29 uTP (LEDBAT congestion control), HTTP/HTTPS + BEP 15 UDP trackers, BEP 5 Mainline DHT, BEP 11 PEX, BEP 3/6/10 peer wire, rarest-first / endgame / Sequential Stream block pickers, and a bounded **64 MiB** disk ring-buffer writer. `TorrentSm` is exhaustively verified across **3,172 states and 37,052 transitions**.
- **Dark-vascular telemetry with zero steady-state allocations:** Live `ui.canvas.Ctx` Bezier peer-swarm vessel ring, dual-axis download/upload ECG waveform, SHA-1 & SHA-256 Merkle piece-verification matrix, queue micro-bitfields with ratio Blood-Type badges (`O-` to `AB+`), and instant flow presets (*Stealth*, *Open Vein*, *Donor*)—audited with **0 contrast findings**, **0 layout findings**, and **0 heap allocations** on unchanged redraws.
- **Hardened against hostile swarms by default:** `std.SecureMap` on all untrusted wire, bencode, and DHT keys; strict BEP 27 private-torrent DHT/PEX isolation; path-traversal and cross-torrent file-clash rejection; culprit-isolated hash-banning; and Bearer-authenticated daemon endpoints protected against DNS rebinding and cross-origin CSRF.

## Visual Tour

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/pieces.webp"><img src="docs/pieces.webp" alt="Leech Piece Matrix and Sequential Stream view"></a><br>
      <strong>Piece Matrix &amp; Sequential Stream</strong><br>
      <sub>Live SHA-1 / BEP&nbsp;52 SHA-256 Merkle verification map, swarm availability heat, in-flight block states, and sequential playhead controls.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/files.webp"><img src="docs/files.webp" alt="Leech Selective File Priorities and Flow Presets view"></a><br>
      <strong>Selective File Tree &amp; Flow Presets</strong><br>
      <sub>Per-file priority toggles (<code>Skip</code>, <code>Low</code>, <code>Normal</code>, <code>High</code>, <code>Immediate</code>), byte-level completion bars, and one-click <em>Stealth</em> / <em>Open Vein</em> / <em>Donor</em> presets.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/seedbox.webp"><img src="docs/seedbox.webp" alt="Leech Remote Seedbox hel1 seeding ring"></a><br>
      <strong>Remote Seedbox Deck (<code>seedbox-hel1</code>)</strong><br>
      <sub>Hot-switch between <code>Local Mac</code> and a remote seedbox daemon—showing the 100% cyan seeding ring, active donor vessels, and ratio Blood-Type badges.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/magnet.webp"><img src="docs/magnet.webp" alt="Leech Add Magnet modal"></a><br>
      <strong><code>+ Add Magnet</code> Intake Modal</strong><br>
      <sub>Magnet URI and <code>.torrent</code> intake with immediate Sequential Stream activation and tracker/DHT peer bootstrap.</sub>
    </td>
  </tr>
</table>

## Benchmarks

All measurements were recorded on **macOS `arm64`** using `--release` builds (`blood 0.0.19`). Every downloaded payload was independently re-hashed piece-by-piece in Python against the `.torrent` SHA-1 manifest (**100% piece match**).

### Real Public-Swarm Throughput & Footprint

| Public Torrent | Mode | Payload & Pieces | Wall Time | Avg / Peak Throughput | Peak Footprint (Max RSS) | CPU (1 Core) | Independent SHA-1 Check |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Blender *Sintel*** (11 files · UDP trackers + DHT) | `--sequential` | 129.3 MB (`987 × 128 KiB`) | **14.9 s** | **8.66 MB/s** / 10.82 MB/s (15–17 peers) | **15.0 MiB** (22.6 MiB) | **14.7%** | **987 / 987 (100%)** |
| **Debian 13.8.0 arm64 Netinst ISO** (HTTP tracker + DHT) | Rarest-first (*Open Vein*) | 737.5 MB (`2,814 × 256 KiB`) | **45.6 s** | **16.18 MB/s** / **22.22 MB/s** (62 peers) | **45.8 MiB** (57.7 MiB)¹ | **25.4%** | **2,814 / 2,814 (100%)** |

<sub>¹ Bounded under Leech’s 64 MiB in-flight disk ring-buffer cap across all 2,814 pieces and 62 concurrent peer connections.</sub>

### Head-to-Head Back-to-Back: Leech vs. `aria2c` 1.37.0

Run back-to-back on the same `macOS arm64` machine and network against the live **Blender *Sintel*** public swarm (`129.3 MB`, rarest-first, fresh output directory per run):

| Client | Language & Binary | Wall Time | Avg Throughput | Peak Footprint (Max RSS) | CPU (1 Core) | SHA-1 Verified |
| --- | --- | --- | --- | --- | --- | --- |
| **Leech** (`blood 0.0.19`) | Blood · **4.6 MiB** (full GUI + daemon + engine) | **27.4 s** | **4.74 MB/s** | **14.8 MiB** (23.0 MiB) | **5.1%** | 987 / 987 |
| **`aria2c` 1.37.0** | C++ · **3.2 MiB** (headless CLI) | **44.2 s** | **2.93 MB/s** | **9.6 MiB** (20.1 MiB) | **1.6%** | 987 / 987 |

> [!NOTE]
> Live public BitTorrent swarms fluctuate naturally with peer selection, unchoke intervals, and remote upload capacity. `aria2c` is a dedicated headless C++ CLI with a smaller baseline footprint (`9.6 MiB` vs. `14.8 MiB`), whereas Leech packs its Metal GUI, HTTP/WebSocket seedbox daemon, and swarm engine into a single `4.6 MiB` zero-`unsafe` executable and finished **1.6× faster** (`27.4 s` vs. `44.2 s`) in the back-to-back run.

### `blood bench` Protocol & Crypto Microbenchmarks

Measured with `blood bench` (`-O3`, macOS `arm64`, [`crates/leech_proto/src/proto_bench.blood`](crates/leech_proto/src/proto_bench.blood)):

| Benchmark | Workload | Median | p95 / Throughput | Max RSS |
| --- | --- | --- | --- | --- |
| `bench_bencode_decode_2814_pieces` | Decode 56 KiB `.torrent` metainfo (2,814 pieces) | **735 ns** | 754 ns p95 | 2.3 MiB |
| `bench_peer_wire_decode_16k_piece` | Decode 16 KiB `Piece` peer-wire frame | **213 ns** | 214 ns p95 (~**4.7M frames/s**) | 2.0 MiB |
| `bench_picker_rarest_first_1024_pieces` | Pick 16 rarest-first blocks across 1,024 pieces | **32.4 µs** | ~**2.0 µs / block** | 2.2 MiB |
| `bench_sha1_verify_256k_piece` | Verify 256 KiB v1 piece (SHA-1) | **87.2 µs** | **3.01 GB/s** | 2.2 MiB |
| `bench_sha256_merkle_256k_piece` | Verify 256 KiB BEP 52 v2 piece (16 KiB-leaf SHA-256 Merkle tree) | **103.2 µs** | **2.54 GB/s** | 2.2 MiB |

Reproduce both suites locally:

```sh
# Microbenchmarks (-O3)
blood bench crates/leech_proto

# End-to-end swarm download + structured JSON telemetry
./leech --download path/to/ubuntu-or-debian.torrent --out ./downloads --stats-json stats.json
```

## Verification & Security

- **182 tests passing, 0 lint findings** across all 7 workspace crates (`blood check`, `blood test`, `blood lint`).
- **Exhaustive state-machine model checking (`pkg/verify`):** `TorrentSm` (`crates/leech_proto/src/session_sm.blood`) is model-checked across **3,172 reachable states and 37,052 transitions**, proving safety invariants and temporal liveness under silent peers, peer churn, pause/resume cycles, and injected piece corruption—supplemented by **3.7M+ seeded fuzz trials** and BEP 52 `libtorrent` reference test vectors.
- **Sanitizers & deterministic property suites:** `leech_engine` passes clean under `--release`, `--asan`, `--tsan`, and `--ubsan`, backed by 5 seeded property suites covering Mainline DHT routing, uTP LEDBAT framing, HTTP/UDP tracker announces, the 64 MiB disk ring cap, and randomized peer/command interleavings.
- **Cross-model adversarial audits:** Four independent cross-model reviews uncovered and resolved **69 defects** across the stack (**11** in `leech_proto`, **24** in `leech_engine`, **7** in `leech_ui` / `leech_preview`, and **27** in `leech_app` / `leech_wasm` / `web/`), including:
  - Strict **BEP 27 private-torrent isolation** (disabling DHT and PEX announces/gossip on private swarms).
  - **Path-traversal and cross-torrent file-clash rejection** before any disk allocation or write.
  - **Culprit-isolated per-block hash banning** so a single poisoned peer cannot stall shared endgame pieces.
  - **Daemon hardening:** Constant-time Bearer token authentication, `Host` header DNS-rebinding guards, and `Origin` CSRF validation on HTTP/WebSocket control routes.
- **Automated visual & allocation gates:** Every headless render runs `ui.lint_contrast_pixels` and `ui.lint_layout` (**0 contrast findings**, **0 layout findings**), and steady-state UI ticks perform **0 heap allocations** when snapshots are unchanged.

## Quick Start & Usage

### Prerequisites

- **macOS on Apple silicon (`arm64`)** for the native Metal window and headless GPU renderer.
- **[Blood `0.0.19`](https://blood-lang.org)** on `PATH` (`export PATH="$HOME/.blood/bin:$PATH"`).
- **`wasm-ld`** (via LLVM or `rustup` `aarch64-apple-darwin` toolchain) to build `web/leech.wasm` via `./web/build-wasm.sh`.

### Build Native & WebAssembly Targets

```sh
export PATH="$HOME/.blood/bin:$PATH"

# Typecheck, run all 182 tests, and lint all 7 workspace crates
blood check
blood test
blood lint crates/leech_core crates/leech_proto crates/leech_engine crates/leech_ui crates/leech_preview crates/leech_app crates/leech_wasm

# Build native release executable (4.6 MiB, 0 unsafe, 0 GC)
blood build leech.app.main --release -o ./leech

# Rebuild browser WebAssembly remote seedbox deck (1.3 MiB, 0 host imports, 19 exports)
./web/build-wasm.sh
```

### Run Modes

**1. Native Desktop GUI (live in-process swarm engine)**

```sh
./leech --save-dir ~/Downloads
# Optional: preload a .torrent or magnet and pick an initial flow preset
./leech --save-dir ~/Downloads --torrent path/to/file.torrent --preset open-vein
```

**2. Interactive Mock Tour (zero network or disk I/O)**

```sh
./leech --mock
```

**3. Headless NAS / VPS Daemon + Browser Wasm Seedbox Deck**

```sh
export LEECH_TOKEN="$(openssl rand -hex 32)"
./leech --daemon --bind 127.0.0.1:7878 --web-dir ./web --save-dir /srv/seedbox --auth-token "$LEECH_TOKEN"
```

Open `http://127.0.0.1:7878` in any browser (or expose over TLS / `wss://` via reverse proxy) to load the `1.3 MiB` `leech.wasm` deck and connect with your Bearer token.

**4. Remote Seedbox Switcher in the Desktop App**

```sh
./leech --seedbox https://seedbox.example.com --auth-token "$LEECH_TOKEN" --host remote
```

Switch live between **Local Mac** and **Remote Seedbox** from the header bar without leaving the native app.

**5. Headless CLI Download & Reproducible JSON Telemetry**

```sh
./leech --download path/to/file.torrent --out ./downloads --sequential --stats-json stats.json
```

**6. Headless GPU Screenshot Lint & 24 fps Demo Recording**

```sh
# Render a deterministic frame and run pixel contrast + layout lints
./leech --headless-render out.png --mock --width 1440 --height 900 --tab swarm

# Render the 288-frame (12 s @ 24 fps) choreographed showcase sequence
./leech --record-demo ./frames --width 1440 --height 900
```

## Workspace Architecture

Pure protocol and UI crates are strictly isolated from OS capabilities so the exact same code compiles natively and to `wasm32-unknown-unknown`:

| Crate / Directory | Role | Effect Capabilities & Footprint |
| --- | --- | --- |
| [`crates/leech_core`](crates/leech_core) | Shared torrent/peer/piece domain types, `@derive(std.Json)` `UiSnapshot` / `UiCommand` wire schema, `LeechSession` service contract, deterministic `MockSwarm` | **Pure** · Wasm-safe |
| [`crates/leech_proto`](crates/leech_proto) | Canonical bencode, `.torrent` v1 / BEP 52 v2 / hybrid + magnet parser, SHA-1 & SHA-256 Merkle verification, bitfields, rarest-first / endgame / Sequential Stream pickers, BEP 3/6/10/11 peer wire, `pkg/verify`-checked `TorrentSm` | **Pure** · Wasm-safe |
| [`crates/leech_engine`](crates/leech_engine) | Structured-concurrency swarm engine: TCP + BEP 29 uTP (LEDBAT), HTTP/HTTPS + BEP 15 UDP trackers, BEP 5 Mainline DHT, BEP 11 PEX, 64 MiB bounded disk ring writer, `LeechSession.Local`, hardened HTTP/WebSocket daemon | `Net`, `Fs`, `Clock`, `Poll`, `Dns`, `Random`, `Tasks` |
| [`crates/leech_ui`](crates/leech_ui) | Dark-vascular `pkg/ui` deck: queue micro-bitfields & Blood-Type ratio badges (`O-`..`AB+`), `ui.canvas.Ctx` pulsing peer-swarm ring, dual-axis ECG monitor, verifying piece matrix, file-tree priorities, flow presets, host switcher, `+ Add Magnet` modal | **Pure** · Wasm-safe (`0` redraw allocs) |
| [`crates/leech_app`](crates/leech_app) | Unified native executable: Metal desktop GUI (local engine + remote WebSocket bridge), `--daemon`, `--download`, `--headless-render`, and `--record-demo` | Native host (**4.6 MiB** release binary) |
| [`crates/leech_wasm`](crates/leech_wasm) + [`web/`](web) | Browser WebAssembly remote seedbox deck (`wasm32-unknown-unknown` `cdylib`) mounted on `ui.web.Surface` + minimal WebSocket/Bearer bootstrap shell | Browser Wasm (**1.3 MiB**, **0 host imports**, 19 exports) |
| [`crates/leech_preview`](crates/leech_preview) | Standalone mock-stream UI preview and headless PNG contrast/layout verification harness | Native preview |

See [`CONVENTIONS.md`](CONVENTIONS.md) for Blood `0.0.19` syntax laws, capability wiring, and workspace tooling recipes.

## Current Status & Roadmap (`v0.1`)

Leech `v0.1` is a working end-to-end desktop client, headless CLI, and remote WebAssembly seedbox daemon verified against live public v1/hybrid swarms. Three areas are queued next on the roadmap:

- **Session persistence across restarts:** Fast-resume state files (persisting verified bitfields, active queue order, per-file priorities, and cumulative ratio counters on disk so daemon/app restarts skip full piece re-verification).
- **RSS / Atom automation:** Watched-feed polling and regex/tag filter rules for unattended seedbox daemons.
- **BEP 52 multi-piece pure-v2 magnet hash exchange (wire messages `21`–`23`):** `.torrent` v2 SHA-256 Merkle piece verification works today; dynamic `hash request` / `hashes` / `hash reject` peer-wire tree fetching for metadata-only pure-v2 magnet links is planned for `v0.2`.
