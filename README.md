<p align="center">
  <img src="docs/cover.png" alt="Transfuse — A BitTorrent client written in Blood" width="1184">
</p>

<p align="center">
  <strong>Fast, memory-safe BitTorrent desktop client and WebAssembly seedbox deck — zero <code>unsafe</code>, zero GC, 5.1&nbsp;MiB binary.</strong><br>
  Watch your swarm in real time, stream media sequentially, and switch between your local machine and a remote seedbox in one interface.
</p>

<p align="center">
  <a href="#try-it">Try it</a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#benchmarks">Benchmarks</a> ·
  <a href="docs/architecture.md">Architecture</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/swarm.webp">
    <img alt="Transfuse touring its live peer-swarm visualizer, dual-axis download/upload ECG, SHA-1/SHA-256 verifying piece matrix, selective file priorities, Donor flow preset, remote seedbox seeding ring, and Add Magnet dialog." src="docs/preview.webp" width="1184">
  </picture><br>
  <sub>12-second capture rendered natively by Transfuse’s Blood UI engine (simulated swarm · <a href="docs/transfuse-demo.mp4">full 1440×900 video</a> · <a href="docs/swarm.webp">still image</a>).</sub>
</p>

## Try it

**Download:** Grab `Transfuse-macOS-arm64.dmg` (macOS 14+ on Apple silicon) or the headless `transfuse-daemon` binary for Linux (`x86_64` / `arm64`) from [GitHub Releases](https://github.com/DuoSRX/transfuse/releases). Double-clicking `.torrent` files or opening `magnet:` links routes directly into the running macOS app.

**Or build from source:** Apple silicon · [Blood](https://blood-lang.org/) `0.0.19` (`export PATH="$HOME/.blood/bin:$PATH"`).

```sh
make demo       # Interactive tour with simulated transfers (no network)
make run        # Build and launch Transfuse.app
make package    # Build and verify dist/Transfuse-macOS-arm64.dmg and ZIP
make test       # Typecheck and run release tests
```

CLI download mode:

```sh
.build/Transfuse --download file.torrent --out ~/Downloads --sequential
```

**Remote seedbox & Docker:** run the 2.4 MiB headless daemon (`crates/transfuse_daemon`, includes the 1.3 MiB WebAssembly UI) on Linux or macOS, or boot it in Docker:

```sh
# Local or headless server (also supports TRANSFUSE_AUTH_TOKEN env var)
transfuse-daemon --bind 127.0.0.1:7878 --web-dir ./web --save-dir ~/seedbox --auth-token "$TRANSFUSE_TOKEN"

# Or via Docker Compose (create ./downloads first)
mkdir -p downloads && TRANSFUSE_AUTH_TOKEN="$TRANSFUSE_TOKEN" docker compose up -d
```

Open `http://127.0.0.1:7878` in any browser to control the daemon over WebSockets, or connect the desktop app with `--seedbox <url> --auth-token "$TRANSFUSE_TOKEN"`. Active torrents, piece bitfields, and file priorities persist atomically across restarts for instant fast-resume.

## What it does

| Desktop & Swarm | Seedbox & Control |
| --- | --- |
| Live pulsing **TCP / µTP** peer-swarm visualizer with arterial download and venous upload vessels. | **Local ↔ Remote Seedbox** switcher inside the desktop app, plus a 1.3 MiB browser Wasm deck served directly by `--daemon`. |
| Dual-axis **ECG throughput monitor** where verified pieces beat in real time. | **Flow presets** (*Stealth* µTP-only 4 MiB/s cap, *Open Vein* uncapped, *Donor* upload-first). |
| **SHA-1 & BEP 52 SHA-256** piece verification matrix with pure-v2 `btmh` magnet support and **Sequential Stream** playback priority. | **Selective file tree** (`Skip`, `Low`, `Normal`, `High`, `Immediate`), **fast-resume persistence**, and **Blood-Type ratio badges** (`O-` to `AB+`). |
| Mainline **DHT**, **PEX**, **BEP 19 HTTP/HTTPS web-seeds**, HTTP/HTTPS & UDP trackers, and a bounded **64 MiB** disk ring buffer. | Strict **BEP 27 private-torrent** isolation, path-clash protection, SSRF-safe web-seeds, and Bearer-authenticated daemon API. |

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/pieces.webp"><img src="docs/pieces.webp" alt="Piece map and Sequential Stream"></a><br>
      <sub><strong>Piece map &amp; Sequential Stream</strong> — live SHA-1 / SHA-256 verification sweep and playback lookahead.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/files.webp"><img src="docs/files.webp" alt="Selective file priorities"></a><br>
      <sub><strong>Selective files</strong> — per-file priority cycling and byte-level progress.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/seedbox.webp"><img src="docs/seedbox.webp" alt="Remote seedbox seeding ring"></a><br>
      <sub><strong>Remote seedbox</strong> — live host switching to a headless daemon with full cyan seeding ring.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/magnet.webp"><img src="docs/magnet.webp" alt="Add Magnet modal"></a><br>
      <sub><strong>Magnet &amp; torrent intake</strong> — instant v1/v2 info-hash validation and sequential toggle.</sub>
    </td>
  </tr>
</table>

## Benchmarks

Measured on Apple M4 Max (`macOS arm64`, `--release`) with rotated interleaved rounds, fresh temp directories, cold DHT, unique listen ports, uncapped rates, and macOS kernel `/usr/bin/time -l` measurements. BEP 19 HTTP `url-list` web-seeds were stripped (keeping byte-identical `info_hash`) so every client ran pure P2P BitTorrent; every downloaded file was independently re-verified piece-by-piece against its `.torrent` SHA-1 hashes.

**Pure P2P swarm comparison** (rotated interleaved rounds, BEP 19 `url-list` stripped; 3 rounds on *Blender Sintel* 129.3 MB and 3-round head-to-head + 2-round 4-client suite on *Debian 13.8.0 arm64 Netinst* 737.5 MB):

| Client | Language | Sintel (129.3 MB) | Debian (737.5 MB)* | Debian CPU time | Peak RSS (Sintel / Debian) |
| --- | --- | --- | --- | --- | --- |
| **Transfuse** | Blood (`0 unsafe`, `0 GC`) | **3.80 s** (**34.0 MB/s**) | **17.2 s mean** (14.9 s best, **43.3 MB/s**) | **4.53 s** *(3.39 s best)* | 39.5 / 56.4 MiB |
| **rqbit 9.1.0** | Rust (`tokio`) | 10.20 s (12.7 MB/s) | 18.6 s mean (16.1 s best, 40.3 MB/s) | 5.12 s | 29.4 / **30.2 MiB** |
| **Transmission 4.1.5** | C++ | 89.97 s (1.5 MB/s) | 178.8 s (4.1 MB/s) | 14.41 s | 40.1 / 35.1 MiB |
| **aria2c 1.37.0** | C++ (CLI) | 46.34 s (2.8 MB/s) | >180 s timeout | — | **18.0 MiB** / — |

**Daemon, Web UI & dependency footprint** (`macOS arm64`):

| Client | Daemon binary | Web UI | Non-system dylibs | Idle daemon RSS |
| --- | --- | --- | --- | --- |
| **Transfuse** | **2.71 MiB** *(5.08 MiB full GUI + daemon)* | 1.45 MiB (Wasm) | **0** *(1 total)* | 14.3 MiB |
| **Transmission 4.1.5** | 2.95 MiB | 0.23 MiB (JS) | 3 *(9 total)* | **12.5 MiB** |
| **rqbit 9.1.0** | 17.07 MiB | Embedded | **0** *(5 total)* | 14.9 MiB |
| **aria2c 1.37.0** | 3.23 MiB *(CLI only)* | None | 6 *(12 total)* | — |

<sub>*Transfuse swept 3/3 Sintel rounds (3.55–4.63 s vs `rqbit` 5.12–11.51 s, using less than half the CPU: 1.01 s vs 2.17 s) and won 2/3 interleaved Debian head-to-head rounds against `rqbit` (14.87 s, 17.90 s, 18.91 s vs `rqbit` 16.09 s, 17.84 s, 21.83 s; peak sustained verified rate **62.6 MB/s**, instantaneous **91.0 MB/s**). With BEP 19 HTTP web-seeds enabled on the original `.torrent` files, Transfuse also verified Sintel in 6.65 s and Debian in 16.16 s. Core protocol microbenchmarks (`blood bench crates/transfuse_proto`, `-O3`): **3.01 GB/s** SHA-1 piece verify · **2.54 GB/s** BEP 52 SHA-256 Merkle · **735 ns** bencode `.torrent` decode · **213 ns** 16 KiB wire frame decode.</sub>

## Built in Blood

Transfuse is written in [Blood](https://blood-lang.org/) with zero `unsafe` and zero garbage collection — from the bencode and BEP 52 Merkle verifiers to the µTP congestion controller, bounded disk ring buffer, and GPU-rendered UI. The UI layer compiles untouched to both native macOS and `wasm32-unknown-unknown`.

See [Inside Transfuse](docs/architecture.md) for the workspace architecture, protocol verification notes, and roadmap, or [CONVENTIONS.md](CONVENTIONS.md) for build and test commands.

[MIT License](LICENSE)
