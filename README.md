<img src="assets/icon.svg" width="64" height="64" alt="Leech">

# Leech

A fast, **zero-`unsafe`**, **zero-GC** BitTorrent desktop client and remote WebAssembly seedbox deck written in the **[Blood](https://blood-lang.org)** programming language (`blood 0.0.19`).

## Architecture

| Crate | Role | Capabilities |
| --- | --- | --- |
| `crates/leech_core` | Shared torrent/peer/piece contracts, `UiSnapshot` / `UiCommand` JSON wire schema, `LeechSession` effect service, deterministic `MockSwarm` | Pure, Wasm-safe |
| `crates/leech_proto` | Canonical bencode, `.torrent` v1/v2 (BEP 52)/hybrid + magnet parser, SHA-1 & SHA-256 Merkle piece verification, bitfields, rarest-first / endgame / Sequential Stream pickers, BEP 3/6/10/11 peer wire, `pkg/verify`-checked `TorrentSm` | Pure, Wasm-safe |
| `crates/leech_engine` | Structured-concurrency swarm engine: TCP + BEP 29 uTP (LEDBAT), HTTP/HTTPS + BEP 15 UDP trackers, BEP 5 Mainline DHT, BEP 11 PEX, 64 MiB bounded disk ring-buffer writer, `LeechSession.Local`, authenticated HTTP/WebSocket daemon | `Net`, `Fs`, `Clock`, `Poll`, `Dns`, `Random`, `Tasks` |
| `crates/leech_ui` | Dark-vascular `pkg/ui` interface: queue with micro-bitfields & ratio Blood-Type badges (`O-` to `AB+`), live `ui.canvas.Ctx` pulsing peer-swarm visualizer, dual-axis ECG throughput waveform, verifying piece-map matrix, Sequential Stream controls, file-tree priorities, flow presets (*Stealth / Open Vein / Donor*), host switcher, `+ Add Magnet` modal | Pure, Wasm-safe |
| `crates/leech_app` | Unified native executable: desktop GUI (live engine + remote seedbox switcher), `--daemon`, `--download`, and `--headless-render` | Native host (`4.6 MiB` release binary) |
| `crates/leech_wasm` + `web/` | Browser WebAssembly remote seedbox deck (`wasm32-unknown-unknown` `cdylib`, `1.3 MiB`, 0 host imports) over `ui.web.Surface` | Browser Wasm |
| `crates/leech_preview` | Standalone mock-stream UI preview and headless PNG contrast/layout harness | Native preview |

See [CONVENTIONS.md](CONVENTIONS.md) for Blood `0.0.19` idioms and workspace tooling commands.

## Build & Run

```sh
export PATH="$HOME/.blood/bin:$PATH"

# Verify workspace (all 7 crates)
blood check
blood test
blood lint crates/leech_core crates/leech_proto crates/leech_engine crates/leech_ui crates/leech_preview crates/leech_app crates/leech_wasm

# Build native release binary (~4.6 MiB)
blood build leech.app.main --release -o ./leech

# Build WebAssembly remote seedbox deck (~1.3 MiB, 0 host imports)
./web/build-wasm.sh
```

### Modes

```sh
# 1. Desktop GUI (wired to live in-process swarm engine)
./leech --save-dir ~/Downloads

# 2. Desktop GUI with mock data stream (no network)
./leech --mock

# 3. Headless NAS/VPS seedbox daemon serving the Wasm deck + authenticated API/WS
./leech --daemon --bind 127.0.0.1:7878 --web-dir ./web --save-dir /srv/seedbox --auth-token "$LEECH_TOKEN"

# 4. Desktop GUI connected to a remote seedbox daemon
./leech --seedbox https://seedbox.example.com --auth-token "$LEECH_TOKEN" --host remote

# 5. Headless CLI download + JSON telemetry
./leech --download path/to/file.torrent --out ./downloads --sequential --stats-json stats.json

# 6. Headless PNG screenshot + contrast/layout lint
./leech --headless-render out.png --mock --width 1440 --height 900 --tab swarm
```

## Verification & Real-Swarm Benchmarks

- **Test Suite:** **157 / 157 tests passing**, 0 lint findings across all 7 workspace crates (including `pkg/verify` state-machine exploration across 3,172 states / 37,052 transitions, BEP 52 libtorrent reference vectors, 5 property tests × 3,000 seeds, `--release`, `--asan`, `--tsan`, and `--ubsan` passes, plus 0 contrast/layout findings on headless UI renders).
- **Adversarial Audits:** Cross-model adversarial audits identified and fixed 11 protocol defects in `leech_proto` and 24 security/concurrency/transport defects in `leech_engine`.
- **Real Public-Swarm Validation (macOS arm64, release build):**

| Legal Public Torrent | Mode | Size & Pieces | Wall Time | Avg / Peak Throughput | Max RSS (Peak Footprint) | CPU (1-core equiv) | Independent Python SHA-1 Check |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Blender *Sintel*** (11 files, UDP trackers + DHT) | `--sequential` | 129.3 MB (`987 × 128 KiB`) | 14.9 s | 8.66 MB/s / 10.82 MB/s (15–17 peers) | 22.6 MiB (`15.0 MiB`) | 14.7% | **987/987 (100% match)** |
| **Debian 13.8.0 arm64 Netinst ISO** (HTTP tracker + DHT) | Rarest-first (`Open Vein`) | 737.5 MB (`2,814 × 256 KiB`) | 45.6 s | 16.18 MB/s / 22.22 MB/s (62 peers) | 57.7 MiB (`45.8 MiB`) | 25.4% | **2,814/2,814 (100% match)** |
