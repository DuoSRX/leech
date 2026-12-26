# Inside Leech

Leech is organized as a seven-crate [Blood](https://blood-lang.org) workspace designed so the protocol core and UI stay strictly free of OS capabilities and compile identically to both native Apple silicon and `wasm32-unknown-unknown`.

## Workspace Map

| Crate | Role | Capabilities |
| --- | --- | --- |
| [`crates/leech_core`](../crates/leech_core) | Shared domain types (`InfoHash`, `PeerId`, `FlowPreset`, `BloodType`), `@derive(std.Json)` `UiSnapshot` / `UiCommand` wire schema, `LeechSession` service, deterministic `MockSwarm` | Pure (Wasm-safe) |
| [`crates/leech_proto`](../crates/leech_proto) | Canonical bencode, `.torrent` v1 / BEP 52 v2 / hybrid + magnet parser, SHA-1 & SHA-256 Merkle piece verification, bitfields, rarest-first / endgame / Sequential Stream pickers, BEP 3/6/10/11 peer wire framing, `TorrentSm` state machine | Pure (Wasm-safe) |
| [`crates/leech_engine`](../crates/leech_engine) | Structured-concurrency swarm engine: TCP + BEP 29 uTP (LEDBAT), HTTP/HTTPS + BEP 15 UDP trackers, BEP 5 Mainline DHT, BEP 11 PEX, bounded 64 MiB disk ring-buffer writer, `LeechSession.Local`, authenticated HTTP/WebSocket daemon | `Net`, `Fs`, `Clock`, `Poll`, `Dns`, `Random`, `Tasks` |
| [`crates/leech_ui`](../crates/leech_ui) | Pure `pkg/ui` deck: queue micro-bitfields & ratio badges, `ui.canvas.Ctx` peer-swarm vessel ring & dual-axis ECG, piece verification matrix, file-tree priority inspector, flow presets, host switcher, `+ Add Magnet` modal | Pure (Wasm-safe) |
| [`crates/leech_app`](../crates/leech_app) | Unified native binary: desktop GUI (local engine + remote seedbox WebSocket client), `--daemon`, `--download`, `--headless-render`, and `--record-demo` | Native host |
| [`crates/leech_wasm`](../crates/leech_wasm) + [`web/`](../web) | `wasm32-unknown-unknown` `cdylib` (`ui.web.Surface`) and minimal browser Canvas2D/WebSocket shell served by `leech --daemon` | Browser Wasm (0 host imports) |
| [`crates/leech_preview`](../crates/leech_preview) | Standalone mock-stream UI preview and offscreen PNG harness | Native preview |

## Protocol & Security Notes

- **Zero `unsafe`, zero GC:** All protocol parsing, crypto verification, networking, disk ring buffering, and UI layout are written in safe Blood with value-semantic ownership and algebraic effects.
- **Bounded memory:** Incoming blocks stage through a hard-capped 64 MiB disk ring buffer and are verified by SHA-1 (v1) or 16 KiB-leaf SHA-256 Merkle tree (BEP 52 v2) before committing.
- **Hostile-swarm hardening:** Untrusted peer/DHT/bencode maps use `std.SecureMap`; multi-file paths reject traversal and cross-torrent clashes; BEP 27 private torrents never touch DHT or PEX; corrupt pieces isolate and ban only verified culprits; daemon routes enforce Bearer token auth (or strict `localhost`/IP `Host` + `Origin` matching when unauthenticated) and CSP/`X-Frame-Options` headers.
- **Verification:** `TorrentSm` is model-checked with `pkg/verify` (3,172 states / 37,052 transitions + temporal liveness under peer churn, silence, pause/resume, and corruption). Run the full suite locally:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
blood bench crates/leech_proto
blood lint crates/leech_core crates/leech_proto crates/leech_engine crates/leech_ui crates/leech_preview crates/leech_app crates/leech_wasm
```

## Planned Next

- Fast-resume session persistence across restarts
- RSS / Atom feed automation for headless seedboxes
- BEP 52 dynamic hash-tree fetching (messages `21`–`23`) for multi-piece pure-v2 magnet links
