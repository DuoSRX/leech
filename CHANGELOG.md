# Changelog

All notable changes to Transfuse are documented in this file.

## [0.4.0] — 2026-12-26

### Performance & Engine Architecture
- **Zero-copy `Piece` wire ingest:** Added borrowed frame scanning directly over reusable per-peer receive inboxes, eliminating per-block 16 KiB `Vec<u8>` allocations and intermediate copies while keeping strict frame-size validation.
- **Off-reactor verify & write pipeline:** Moved SHA-1 / BEP 52 SHA-256 piece verification and positional `write_at` writes onto four bounded worker tasks with strict 64 MiB `DiskRing` budget accounting, pooled piece buffer reuse, and poller/CLI completion wakeups.
- **Bounded persistent descriptors:** Reused validated no-follow writable file descriptors across piece writes with ordered `FileStamp` updates and clean draining on pause, recheck, remove, and completion, while preserving symlink-escape refusal.
- **Batched request pipelining & fast picker:** Batched contiguous block requests per peer and avoided rescanning in-flight reservations outside endgame.
- **Benchmarks (Apple M4 Max, SHA-256 verified, 3-run median):**
  - `512 MiB × 4` local C `mmap` seeders: **5,560.3 MiB/s** wire (**92.1 ms**, **0.18 s** wall, **0.64 CPU s/GiB**) — **3.0× faster** than `rqbit 9.1.0` at **5.2× lower CPU**.
  - `128 MiB × 1` local C `mmap` seeder: **1,900.0 MiB/s** wire (**67.4 ms**, **0.10 s** wall, **0.96 CPU s/GiB**) — **2.9× faster** than `rqbit 9.1.0` at **4.0× lower CPU**.

### Tooling & CLI
- Added reproducible offline loopback benchmark suite (`bench/local_seeder.c`, `bench/run_local_bench.py`).
- Added repeatable `--peer HOST:PORT` CLI flag for explicit LAN/loopback peer seeding without relaxing remote SSRF protections.
- Updated peer ID prefix to `-TF0040-` and BEP 10 client string to `Transfuse/0.4.0`.

---

## [0.3.0] — 2026-12-26

### Added
- **BEP 19 HTTP/HTTPS web-seeds (`url-list`):** Single-file and multi-file support with RFC 3986 path encoding, 2 MiB contiguous HTTP `Range` batching, safe redirects without HTTPS downgrade, strict SSRF private-IP rejection, SHA-1/SHA-256 verification, failure backoff, and P2P endgame yielding.
- **Actionable disk error reporting & macOS Downloads TCC prompt:** `DiskRing` now surfaces exact OS errors and paths (instead of generic `Cannot write verified piece`), and bundled `Transfuse.app` probes `save_dir` on the main thread at window launch so macOS triggers the Downloads permission prompt cleanly.

### Performance
- Adaptive BDP request window (`8..128` blocks/peer), per-peer piece affinity (`Picker.pick_from` / `Picker.pick_untouched`), burst peer dialing (16 candidates/tick), reused-buffer TCP draining with writable poll interest, IPv4-first HTTP DNS (`V4FirstLookup`), `&numwant=200` tracker announces, parallel DHT bootstrap DNS, and `DiskRing` buffer recycling + `stat_fd` stamping.

---

## [0.2.0] — 2026-12-26

### Added
- **Project renamed to Transfuse** (bundle ID `com.duosrx.transfuse`, peer ID `-TF0020-`, `.transfuse-session.json`, `TRANSFUSE_AUTH_TOKEN`).
- **BEP 52 hash messages (21–23) & pure-v2 magnets:** Full Merkle piece-layer exchange (`HashRequest`, `Hashes`, `HashReject`) enabling multi-piece downloads starting from bare `btmh` magnets.
- **Atomic fast-resume persistence:** Crash-safe session snapshots with file size + mtime stamps, symlink-safe root verification, and reserved session path protection.
- **Desktop UX & macOS integration:** Right-click and `⋯` card context menus, full keyboard shortcuts & `?` overlay, persisted Settings modal (`0600` preferences), native `.torrent` picker & drag-and-drop, LaunchServices `magnet:` / `.torrent` open events, Reveal in Finder, Copy Magnet/Hash, queue search & sort, Pause All / Resume All, macOS menu bar, completion notifications, quit confirmation, and Wasm clipboard/file picker.
- **Default Mainline DHT bootstrap & IPv4-first DNS:** Out-of-the-box DHT bootstrap nodes with deeper cold lookups and retry when peer-starved.
- **Headless Linux daemon & Docker:** Standalone `transfuse-daemon` binaries (`x86_64` / `arm64`) with embedded 1.4 MiB Wasm seedbox deck, `Dockerfile`, and `docker-compose.yml`.

---

## [0.1.0] — 2026-12-25

### Added
- Initial release written in Blood with zero `unsafe` and zero GC.
- BitTorrent v1/v2/hybrid protocol core (`transfuse_proto`), TCP & µTP (BEP 29 LEDBAT) swarm engine (`transfuse_engine`), Mainline DHT, PEX, HTTP/UDP trackers, BEP 27 private-torrent isolation, and 64 MiB bounded disk ring.
- Dark-vascular GPU-rendered desktop UI (`transfuse_ui`) with live peer-swarm visualizer, dual-axis ECG throughput monitor, piece verification matrix, selective file priorities, Sequential Stream mode, Flow Presets (*Stealth*, *Open Vein*, *Donor*), and remote seedbox switcher.
- Same Blood UI compiled to WebAssembly (`transfuse_wasm`) served by `--daemon`.
