# Transfuse engine

Build the headless daemon on Linux x86_64, Linux arm64 or macOS arm64 with Blood 0.0.19. On Ubuntu 24.04, install `clang-19`, `lld-19`, `libclang-rt-19-dev-wasm32`, `git`, `curl` and `make` first.

```sh
export PATH="$HOME/.blood/bin:/usr/lib/llvm-19/bin:$PATH"
scripts/install-blood.sh
blood pkg fetch
make daemon wasm
.build/transfuse-daemon --save-dir ./downloads
```

Linux release archives include the web deck. Run `./transfuse-daemon --save-dir ./downloads` from the extracted directory. Blood 0.0.19 compiles for x86-64-v3 (Haswell or newer) and ARMv8.2 with LSE, so older processors such as the Raspberry Pi 4 cannot run them.

For Docker Compose, create `./downloads` writable by UID 1000 (Compose refuses to start without it), set `TRANSFUSE_AUTH_TOKEN` in the environment and run `docker compose up --build -d`. Compose publishes the deck on the host loopback address and the peer ports on all interfaces.

The HTTP listener defaults to `127.0.0.1:7878`. Use `--bind IP:PORT` (including `[::]:7878` for IPv6). The peer listener uses TCP and UDP on `0.0.0.0:6881`. Change it with `--peer-port`. SIGINT and SIGTERM flush the session before shutdown. Pass `--bootstrap HOST:PORT` for each initial DHT contact. The engine asks them again every 15 seconds until one answers. The engine does not ship a public bootstrap list. Trackers and numeric `x.pe` magnet hints also supply peers.

Use a dedicated download directory. A multi-file torrent gets its own folder in it, named after the torrent. The engine refuses a second transfer that would write to a file that another one uses. Remote add commands must omit `save_dir` or set it to null. They use the daemon's configured directory. Keep the control listener on loopback unless you have configured access controls. The daemon speaks plain HTTP and WS. For remote use, set `TRANSFUSE_AUTH_TOKEN` and terminate TLS at a reverse proxy. The standalone daemon also accepts `--auth-token TOKEN`, which overrides the environment variable and may expose the token in the process list. The token protects the API and WebSocket handshake. The static deck loads before token entry. Browser WebSockets offer the token as a second subprotocol alongside `transfuse.v1`. Avoid logging the `Sec-WebSocket-Protocol` header.

The daemon answers 403 to requests that a page on another site could have sent:

- If a request has an `Origin` header, it must match the `Host` header. A reverse proxy must therefore pass the original `Host` on (`proxy_set_header Host $http_host;` in nginx).
- Without a token, `Host` must be `localhost` or an IP address. A DNS name needs a token, because the name could belong to a stranger who points it at this machine.

| Route | Contract |
| --- | --- |
| `GET /api/v1/health` | Version and health JSON |
| `GET /api/v1/snapshot` | Latest `transfuse.core.UiSnapshot` |
| `POST /api/v1/command` | A JSON `UiCommand`. Success acknowledges queue admission. Observe subsequent snapshots for changes. |
| `GET /ws` | Upgrade to WebSocket. Send JSON `UiCommand` text frames and receive JSON `DaemonEvent` frames. |
| `GET /`, `GET /index.html`, `GET /transfuse.wasm`, `GET /deck.js` | Only these assets are served from `--web-dir`. |

For in-process use, create an `EngineHandle`, fork a worker that owns a `SwarmEngine` and calls `run`, and provide `transfuse.engine.TransfuseSession.Local(handle)` to the UI. Call `handle.shutdown()` before joining the worker and consume the handle with `close()` after joining. The lower-level `Network.bind` and `SwarmEngine.step` APIs support caller-driven peer I/O. The long-running `run` loop also schedules tracker jobs and publishes snapshots.

The shared staging budget defaults to 64 MiB of piece payload. Each active piece reserves its full length. Network buffers, hashes and metadata are separate. A pure v2 magnet fetches its BEP 52 piece layers from peers after the BEP 9 info dictionary. The daemon restores the queue from `SAVE_DIR/.transfuse-session.json` and saves changes every five seconds. It checks a transfer again if one of its verified files changed size or modification time since. Choose a different file with `--state-file PATH` or disable loading and saving with `--no-resume`. The engine does not contact trackers on private or loopback addresses.
