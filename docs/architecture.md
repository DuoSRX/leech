# Inside Transfuse

Transfuse is organized as an eight-crate [Blood](https://blood-lang.org) workspace designed so the protocol core and UI stay strictly free of OS capabilities and compile identically to native Apple silicon, headless Linux (`x86_64` / `arm64`), and `wasm32-unknown-unknown`.

## Workspace Map

| Crate | Role | Capabilities |
| --- | --- | --- |
| [`crates/transfuse_core`](../crates/transfuse_core) | Shared domain types (`InfoHash`, `PeerId`, `FlowPreset`, `BloodType`), `@derive(std.Json)` `UiSnapshot` / `UiCommand` wire schema, `TransfuseSession` service, deterministic `MockSwarm` | Pure (Wasm-safe) |
| [`crates/transfuse_proto`](../crates/transfuse_proto) | Canonical bencode, `.torrent` v1 / BEP 52 v2 / hybrid + magnet parser, SHA-1 & SHA-256 Merkle piece verification & proof validation, bitfields, rarest-first / endgame / Sequential Stream pickers, BEP 3/6/10/11/52 peer wire framing (including hash messages `21`–`23`), `TorrentSm` state machine | Pure (Wasm-safe) |
| [`crates/transfuse_engine`](../crates/transfuse_engine) | Structured-concurrency swarm engine: TCP + BEP 29 uTP (LEDBAT), HTTP/HTTPS + BEP 15 UDP trackers, BEP 5 Mainline DHT, BEP 11 PEX, BEP 52 dynamic hash-tree exchange for pure-v2 magnets, bounded 64 MiB disk ring-buffer writer, atomic fast-resume session persistence, `TransfuseSession.Local`, authenticated HTTP/WebSocket daemon | `Net`, `Fs`, `Clock`, `Poll`, `Dns`, `Random`, `Tasks`, `Stdio` |
| [`crates/transfuse_ui`](../crates/transfuse_ui) | Pure `pkg/ui` deck: queue micro-bitfields & ratio badges, `ui.canvas.Ctx` peer-swarm vessel ring & dual-axis ECG, piece verification matrix, file-tree priority inspector, flow presets, host switcher, `+ Add Magnet` modal | Pure (Wasm-safe) |
| [`crates/transfuse_app`](../crates/transfuse_app) | Unified macOS native binary: desktop GUI (local engine + remote seedbox WebSocket client + live `magnet:`/`.torrent` AppleEvents), `--daemon`, `--download`, `--headless-render`, and `--record-demo` | Native macOS host |
| [`crates/transfuse_daemon`](../crates/transfuse_daemon) | Headless Linux (`x86_64` / `arm64`) & macOS seedbox binary with zero UI dependencies (`--bind`, `--web-dir`, `--save-dir`, `--auth-token` / `TRANSFUSE_AUTH_TOKEN`, `--state-file`, `--no-resume`) + multi-stage non-root [`Dockerfile`](../Dockerfile) & [`docker-compose.yml`](../docker-compose.yml) | Headless POSIX host |
| [`crates/transfuse_wasm`](../crates/transfuse_wasm) + [`web/`](../web) | `wasm32-unknown-unknown` `cdylib` (`ui.web.Surface`) and minimal browser Canvas2D/WebSocket shell served by `transfuse --daemon` | Browser Wasm (0 host imports) |
| [`crates/transfuse_preview`](../crates/transfuse_preview) | Standalone mock-stream UI preview and offscreen PNG harness | Native preview |

## Protocol & Security Notes

- **Zero `unsafe`, zero GC:** All protocol parsing, crypto verification, networking, disk ring buffering, and UI layout are written in safe Blood with value-semantic ownership and algebraic effects.
- **Bounded memory:** Incoming blocks stage through a hard-capped 64 MiB disk ring buffer and are verified by SHA-1 (v1) or 16 KiB-leaf SHA-256 Merkle tree (BEP 52 v2) before committing.
- **Fast-resume persistence:** Active torrents, verified piece bitfields, BEP 52 piece layers, file priorities, flow preset, and per-file size + mtime fingerprints serialize atomically to `.transfuse-session.json` (`0600` permissions, ordered flush before rename). Any backing-file size or mtime mismatch automatically falls back to piece re-verification.
- **Hostile-swarm hardening:** Untrusted peer/DHT/bencode maps use `std.SecureMap`; multi-file paths reject traversal, symlinks escaping the save root, session-file collisions, and cross-torrent clashes; BEP 27 private torrents never touch DHT or PEX; corrupt pieces and tampered Merkle proofs isolate and ban verified culprits; daemon routes enforce Bearer token auth (or strict `localhost`/IP `Host` + `Origin` matching when unauthenticated) and CSP/`X-Frame-Options` headers.
- **Verification:** `TorrentSm` is model-checked with `pkg/verify` (3,172 states / 37,052 transitions + temporal liveness under peer churn, silence, pause/resume, and corruption). Run the full suite locally:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
blood bench crates/transfuse_proto
blood lint crates/transfuse_core crates/transfuse_proto crates/transfuse_engine crates/transfuse_ui crates/transfuse_preview crates/transfuse_app crates/transfuse_wasm crates/transfuse_daemon
```

## Planned Next

- RSS / Atom feed automation and watch-folder rules for headless seedboxes
- Native IPv6 dual-stack peer & DHT transport
- Optional bandwidth schedules and per-torrent share-ratio stop rules
