<p align="center">
  <img src="docs/cover.png" alt="Transfuse — A BitTorrent client written in Blood" width="1184">
</p>

<p align="center">
  <strong>Fast, memory-safe BitTorrent desktop client and WebAssembly seedbox deck — zero <code>unsafe</code>, zero GC, 4.7&nbsp;MiB binary.</strong><br>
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
| Mainline **DHT**, **PEX**, HTTP/HTTPS & UDP trackers, and a bounded **64 MiB** disk ring buffer. | Strict **BEP 27 private-torrent** isolation, path-clash protection, and Bearer-authenticated daemon API. |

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

Measured on macOS `arm64` (`--release`) against real public swarms; every downloaded file was independently re-verified piece-by-piece against its `.torrent` SHA-1 hashes.

| Public swarm | Mode | Size | Time | Avg / Peak speed | Peak memory | CPU |
| --- | --- | --- | --- | --- | --- | --- |
| **Blender *Sintel*** (11 files, UDP + DHT) | Sequential | 129.3 MB | **14.9 s** | 8.66 / 10.82 MB/s | **15.0 MiB** | 14.7% |
| **Debian 13.8.0 arm64 Netinst** (HTTP + DHT) | Open Vein (62 peers) | 737.5 MB | **45.6 s** | 16.18 / 22.22 MB/s | **45.8 MiB** | 25.4% |

**Back-to-back vs. `aria2c` 1.37.0** on *Sintel* (129.3 MB, rarest-first, same machine and network):

| Client | Binary | Time | Avg speed | Peak memory | CPU |
| --- | --- | --- | --- | --- | --- |
| **Transfuse** (Blood) | 4.7 MiB (GUI + daemon + engine) | **27.4 s** | **4.74 MB/s** | 14.8 MiB | 5.1% |
| **`aria2c` 1.37.0** (C++) | 3.2 MiB (headless CLI) | 44.2 s | 2.93 MB/s | 9.6 MiB | 1.6% |

<sub>Public swarm speeds vary with peer unchoking. Core protocol microbenchmarks (`blood bench crates/transfuse_proto`, `-O3`): **3.01 GB/s** SHA-1 piece verify · **2.54 GB/s** BEP 52 SHA-256 Merkle · **735 ns** bencode `.torrent` decode · **213 ns** 16 KiB wire frame decode.</sub>

## Built in Blood

Transfuse is written in [Blood](https://blood-lang.org/) with zero `unsafe` and zero garbage collection — from the bencode and BEP 52 Merkle verifiers to the µTP congestion controller, bounded disk ring buffer, and GPU-rendered UI. The UI layer compiles untouched to both native macOS and `wasm32-unknown-unknown`.

See [Inside Transfuse](docs/architecture.md) for the workspace architecture, protocol verification notes, and roadmap, or [CONVENTIONS.md](CONVENTIONS.md) for build and test commands.

[MIT License](LICENSE)
