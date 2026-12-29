[![BloodPkg](https://bloodpkg.org/badge/duosrx/transfuse.svg)](https://bloodpkg.org/pkg/duosrx/transfuse/)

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

**Download:** Install via Homebrew on Apple silicon:

```sh
brew install --cask duosrx/tap/transfuse
```

Or grab `Transfuse-macOS-arm64.dmg` (macOS 14+ on Apple silicon) or the headless `transfuse-daemon` binary for Linux (`x86_64` / `arm64`) from [GitHub Releases](https://github.com/DuoSRX/transfuse/releases). Double-clicking `.torrent` files or opening `magnet:` links routes directly into the running macOS app.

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

**Stream to a local player**

Choose **Stream in Player** from a local torrent’s menu or a media row in **Files**. Transfuse copies the URL and opens IINA, VLC, or the default URL handler, in that order. Seeking prioritizes the requested pieces. Playback waits for verified bytes.

```sh
.build/Transfuse --stream movie.torrent --out ~/Downloads --player vlc
.build/Transfuse --stream "$MAGNET" --file 2 --player none
```

The CLI prints a private loopback URL once metadata arrives and serves until Ctrl-C. Use `--player iina`, `vlc`, `open`, or `none` to override automatic launch. File indices start at zero. Without `--file`, Transfuse chooses the largest wanted media file, falling back to the largest wanted file.

Keep the URL private. It grants access to that file while the session is active. Opening another file replaces the session. Pausing or removing the transfer closes it. Desktop sessions also close after one minute without a player connection.

The engine tries NAT-PMP and then UPnP IGD for its TCP and UDP peer port. NAT-PMP tries the local network’s `.1` address. No player or dashboard ports are forwarded. Use `--peer-bind 127.0.0.1` for a loopback-only swarm without router discovery.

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

Reproducible offline loopback benchmarks (`python3 bench/run_local_bench.py`) measured on Apple M4 Max (`macOS arm64`, `--release`) against identical in-memory C `mmap` BEP 3/6/10 seeders (`bench/local_seeder.c`) over local IPv4, 3 rotated rounds each, with independent full-file SHA-256 verification and macOS kernel `/usr/bin/time -l` measurements.

**512 MiB × 4 local seeders** (1 MiB pieces, 3-run median):

| Client | Language | Wire MiB/s | Wire Time | Wall Time | CPU s/GiB | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Transfuse** | Blood (`0 unsafe`, `0 GC`) | **5,560.3** *(5.43 GiB/s)* | **92.1 ms** | **0.18 s** | **0.64** | 37.1 MiB |
| **rqbit 9.1.0** | Rust (`tokio`) | 1,856.0 | 275.9 ms | 0.57 s | 3.30 | **16.8 MiB** |
| **aria2c 1.37.0** | C++ (CLI) | 265.3 | 1,930.0 ms | 5.97 s | 2.84 | 18.6 MiB |
| **Transmission 4.1.5** | C++ | 167.6 | 3,055.6 ms | 13.83 s* | 0.98 | 25.1 MiB |

**128 MiB × 1 local seeder** (256 KiB pieces, 3-run median):

| Client | Language | Wire MiB/s | Wire Time | Wall Time | CPU s/GiB | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| **Transfuse** | Blood (`0 unsafe`, `0 GC`) | **1,900.0** | **67.4 ms** | **0.10 s** | **0.96** | 18.4 MiB |
| **rqbit 9.1.0** | Rust (`tokio`) | 659.3 | 194.1 ms | 0.41 s | 3.84 | 16.0 MiB |
| **aria2c 1.37.0** | C++ (CLI) | 272.1 | 470.4 ms | 4.51 s | 2.48 | **14.6 MiB** |
| **Transmission 4.1.5** | C++ | 42.1 | 3,039.7 ms | 14.23 s* | 1.44 | 21.3 MiB |

**Daemon, Web UI & dependency footprint** (`macOS arm64`):

| Client | Daemon binary | Web UI | Non-system dylibs | Idle daemon RSS |
| --- | --- | --- | --- | --- |
| **Transfuse** | **2.76 MiB** *(5.12 MiB full GUI + daemon)* | 1.44 MiB (Wasm) | **0** *(1 total)* | 14.3 MiB |
| **Transmission 4.1.5** | 2.95 MiB | 0.23 MiB (JS) | 3 *(9 total)* | **12.5 MiB** |
| **rqbit 9.1.0** | 17.07 MiB | Embedded | **0** *(5 total)* | 14.9 MiB |
| **aria2c 1.37.0** | 3.23 MiB *(CLI only)* | None | 6 *(12 total)* | — |

<sub>*Wire throughput is measured inside the local C seeders from first block request to last piece sent (excluding Transmission's ~10 s idle rechoke delay from wire speed; included in wall time). On public internet swarms (pure P2P, BEP 19 stripped), Transfuse also swept 3/3 rotated rounds on *Blender Sintel* 129.3 MB (**3.80 s** / 34.0 MB/s vs `rqbit` 10.20 s) and reached **62.6 MB/s** sustained verified on *Debian 13.8 arm64*. Core protocol microbenchmarks (`blood bench crates/transfuse_proto`, `-O3`): **3.01 GB/s** SHA-1 piece verify · **2.54 GB/s** BEP 52 SHA-256 Merkle · **735 ns** bencode `.torrent` decode · **213 ns** 16 KiB wire frame decode.</sub>

## Built in Blood

Transfuse is written in [Blood](https://blood-lang.org/) with zero `unsafe` and zero garbage collection — from the bencode and BEP 52 Merkle verifiers to the µTP congestion controller, bounded disk ring buffer, and GPU-rendered UI. The UI layer compiles untouched to both native macOS and `wasm32-unknown-unknown`.

See [Inside Transfuse](docs/architecture.md) for the workspace architecture, protocol verification notes, and roadmap, or [CONVENTIONS.md](CONVENTIONS.md) for build and test commands.

[Changelog](CHANGELOG.md) · [MIT License](LICENSE)
