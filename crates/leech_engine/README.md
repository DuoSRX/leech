# Leech engine

Build the headless daemon from the workspace root with Blood 0.0.19.

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood pkg lock
blood build leech.app.main --release -o ./leech
./leech --daemon --bind 127.0.0.1 --port 7878 --save-dir /tmp/leech-data
./leech_daemon --save-dir ./Downloads --web-dir ./web
```

The HTTP listener defaults to `127.0.0.1:8080`. The peer listener uses TCP and UDP on `0.0.0.0:6881`. Use `--bind`, `--port`, `--peer-bind` and `--peer-port` to change them. SIGINT and SIGTERM shut down the session. Pass `--bootstrap HOST:PORT` for each initial DHT contact. The engine asks them again every 15 seconds until one answers. The daemon refuses to start only if none of the names resolve. The engine does not ship a public bootstrap list. Trackers and numeric `x.pe` magnet hints also supply peers.

Use a dedicated download directory. A multi-file torrent gets its own folder in it, named after the torrent. The engine refuses a second transfer that would write to a file that another one uses. Remote add commands must omit `save_dir` or set it to null. They use the daemon's configured directory. Keep the control listener on loopback unless you have configured access controls. The daemon speaks plain HTTP and WS. For remote use, set `--auth-token TOKEN` and terminate TLS at a reverse proxy. The token applies to all routes, including static files and the WebSocket handshake. A browser client that cannot set the Authorization header during an upgrade needs the proxy to authenticate the session and supply that header.

The daemon answers 403 to requests that a page on another site could have sent:

- If a request has an `Origin` header, it must match the `Host` header. A reverse proxy must therefore pass the original `Host` on (`proxy_set_header Host $http_host;` in nginx).
- Without `--auth-token`, `Host` must be `localhost` or an IP address. A DNS name needs a token, because the name could belong to a stranger who points it at this machine.

| Route | Contract |
| --- | --- |
| `GET /api/v1/health` | Version and health JSON |
| `GET /api/v1/snapshot` | Latest `leech.core.UiSnapshot` |
| `POST /api/v1/command` | A JSON `UiCommand`. Success acknowledges queue admission. Observe subsequent snapshots for changes. |
| `GET /ws` | Upgrade to WebSocket. Send JSON `UiCommand` text frames and receive JSON `DaemonEvent` frames. |
| `GET /`, `GET /index.html`, `GET /leech.wasm` | Only these assets are served from `--web-dir`. |

For in-process use, create an `EngineHandle`, fork a worker that owns a `SwarmEngine` and calls `run`, and provide `leech.engine.LeechSession.Local(handle)` to the UI. Call `handle.shutdown()` before joining the worker and consume the handle with `close()` after joining. The lower-level `Network.bind` and `SwarmEngine.step` APIs support caller-driven peer I/O. The long-running `run` loop also schedules tracker jobs and publishes snapshots.

The shared staging budget defaults to 64 MiB of piece payload. Each active piece reserves its full length. Network buffers, hashes and metadata are separate. Use a torrent file for multi-piece v2 files that require BEP 52 piece layers. BEP 9 transfers the info dictionary alone. A restarted daemon can recheck files when the torrent is added again. Queue state is in memory. The engine does not contact trackers on private or loopback addresses.
