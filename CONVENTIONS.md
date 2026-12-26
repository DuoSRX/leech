# Transfuse — Blood v0.0.19 Conventions & Grounding Guide

All code in this repository targets **Blood `0.0.19` (`#54f5e63e`)** with **zero `unsafe`** and **zero GC**.
Always export `PATH="$HOME/.blood/bin:$PATH"` before invoking `blood`.

## 1. Exact CLI Commands

```sh
export PATH="$HOME/.blood/bin:$PATH"

# Lock / fetch Blood packages (if package.blood deps change)
blood pkg lock

# Typecheck & ownership check (workspace-wide or single package/path)
blood check
blood check crates/transfuse_core
blood --json check

# Run tests (all workspace or filtered)
blood test
blood test crates/transfuse_proto
blood test -k bencode --show-output
blood test --seeds 0:32 crates/transfuse_proto

# Lint before finishing any task (target workspace crate to skip fetched std/pkg deps)
blood lint crates/transfuse_core

# Inspect stdlib / pkg / workspace signatures (NEVER guess API names!)
blood map --sig 'std.sys.Net.*'
blood show std.crypto.Sha256 --sig
blood guide language
blood guide effects
blood guide ui
blood guide testing

# Build native & Wasm targets (local rustup provides wasm-ld on this machine)
blood build transfuse.app.main --release -o ./transfuse
BLOOD_WASM_LD="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld" \
  blood build transfuse_wasm --target wasm32-unknown-unknown --emit cdylib -o ./web/transfuse.wasm
```

Full signature indexes are on disk for fast `rg` lookup:
- `~/.blood/toolchains/v0.0.19/share/skill/std.sig`
- `~/.blood/toolchains/v0.0.19/share/skill/pkg.sig`

## 2. Blood Syntax Laws (Do NOT write Rust or Zig syntax!)

- **Namespaces & paths:** Start every file with `namespace transfuse.core` (dot paths, **never `::`**). There are **no `use`/`import` statements**: write qualified paths (`std.crypto.sha256`, `transfuse.core.InfoHash`) or bare `@prelude` names (`Vec`, `Option`, `Result`, `Map`, `Set`, `Eq`, `Ord`, `Hash`, `Copy`, `Show`).
- **Comments & semicolons:** Only `//` and `///` (no `/* */`). Omit trailing `;` on statements (except inside `service { fn op(...) -> R; }` declarations).
- **Bindings & ownership:**
  - `let x = 0u64` is **mutable by default** — **never write `let mut`**.
  - Function parameters are read-only borrows by default (`x: T`). Use `mut x: T` for exclusive mutable borrow and `move x: T` for ownership transfer; **repeat `mut` / `move` at call sites** (`push_item(mut xs, move item)`), except dot-method receivers auto-pass `mut` (`xs.push(move item)`).
  - No lifetime syntax (`'a` does not exist). Return borrowed views with `-> view T from { src }` or `-> [u8] from { src }`.
  - No `as` casts! Use `.to_u8()`, `.to_u16()`, `.to_u32()`, `.to_u64()`, `.to_i64()`, `.to_f32()`, `.to_f64()`.
  - Untyped numeric literals can trigger `untyped_literal`: annotate (`let n: u64 = 0`) or suffix (`0u64`, `0u32`, `0u8`, `16384u32`).
  - Arithmetic `+`, `-`, `*` and shifts trap on overflow; use `@overflow(wrap)` on wrapping hash/bit-twiddling functions.
- **Enums & Option/Result:**
  - Never write bare `Some(x)`, `None`, `Ok(x)`, `Err(e)`. Write `.Some(x)` / `.None` when the type is known, else `Option<T>.None` / `Option.Some(x)` / `Result.Ok(x)`.
  - Pattern guards & tests: `if x is .Some(v) { ... }`, `let .Some(v) = x else { return }`, `match x { .A => 1, .B { n } => n }`.
- **Loops:**
  - `for i in 0u64..n { ... }`, `for x in xs { ... }` (borrow), `for x in mut xs { ... }`, `for x in move xs { ... }`.
  - Stateful loops: `loop (i: u64 = 0, acc: u64 = 0) { if i >= n { break acc } continue(i + 1, acc + i) }`.
  - Parenthesize trailing-brace closures inside `if`/`while`/`for` conditions.
- **Length & cloning:**
  - Always `.len()` (method, **not** `.len` field — except inside `requires` clauses on slices where both or `.len()` work; prefer `.len()`).
  - `.clone()` is built in: **never** put `Clone` in `@derive(...)` and never `impl std.Clone`.
  - Prefer zero-copy views (`v.get_view(i)`, `v.view_of()[a..b]`, `m.get_view(k)`) over `.get(i)` / `.slice(a, b)` which clone.
  - No `move v[i]`: use `v.remove(i)?`, `v.swap_remove(i)?` (fail `{ std.NotFound }`), `std.Vec.replace(mut v, i, move x)`, or `std.Vec.take(mut v, i)` (requires `std.Default`).
  - Array literals `[a, b]` infer `[T; N]` unless typed: annotate `let xs: Vec<T> = [a, b]` when you want a `Vec<T>`.
  - Return slices `[T] from { s }` (using `v.view_of()`) rather than `view Vec<T>` when callers iterate with `for x in ...`.
  - No `String` type: use `str` (owned UTF-8, 24B inline up to 23B) or `std.bytes.Bytes` (byte buffer).
  - `region` and `recur` are reserved keywords: escape as `r#region` if needed.

## 3. Effects, Services & Error Handling

- Return type comes **before** `needs` and `fails`:
  ```blood
  pub fn read_piece(path: str, off: u64, len: u64) -> Vec<u8>
      needs { std.sys.Fs }
      fails { std.sys.IoError }
  {
      let fd = std.sys.Fs.open(path, std.sys.OpenHow.ReadOnly)?
      defer std.sys.Fs.close_quiet(move fd)
      std.sys.Fs.read_exact_at(fd, off, len)?
  }
  ```
- Fail with `fail MyError { ... }` or shorthand `fail .Variant { ... }` when unique.
- Propagate with `?`, default with `??`, handle with `try { ... } catch { ErrType.Var { .. } => fallback }`.
- **Always use Blood's built-in system services** (`std.sys.Net`, `std.sys.Fs`, `std.sys.Clock`, `std.sys.Poll`, `std.sys.Dns`, `std.sys.Random`, `std.tasks.Tasks`) rather than wrapping OS syscalls. Provide `std.sys.Host` and `std.tasks.PoolTasks` at `main`, and deterministic layers (`std.sys.MemFs`, `std.sys.Clock.Test`, `std.tasks.Tasks.Deterministic`, `std.sim.NetCtrl.SimNet`) in tests.
- **Security:** For maps/sets keyed by untrusted peer/DHT/bencode data, use `std.SecureMap<K, V>` instead of unseeded `Map<K, V>`.

## 4. JSON & Wire Contracts (`@derive(std.Json)`)

- `@derive(std.Json)` supports `bool`, ints (`u8..u64`, `i8..i64`), `f32`, `f64`, `str`, `Vec<T>`, `Option<T>`, `Map<str, T>`, structs, and enums.
- Fixed arrays like `[u8; 20]` do **not** implement `std.Json`: keep fixed arrays in internal protocol types (`transfuse.core.InfoHash`, `PeerId`) and serialize hex `str` / `Vec<u8>` in `UiSnapshot` & `UiCommand`.

## 5. Concurrency & Verification

- Structured concurrency (`needs { std.tasks.Tasks }`): `scope { ... }`, `scope(max_concurrency = N) { ... }`, `fork { ... }`, `all { ... }`, `race { ... }`, `with_timeout(dur) { ... }`.
- Sync primitives: `std.sync.Channel<T>` (linear — consume with `Channel.release` or `close_drain`), `std.sync.Mutex<T>`, `std.sync.Atomic<T>`, `std.sync.Shared<T>`.
- Property & model checking (`pkg/verify` in `test_deps`):
  - `verify.property(seed: 1, trials: 200) { mut t => ... }`
  - `verify.Model<S, A>` + `verify.spec(model).explore(...)` + `verify.Temporal<S, A, P, K>` for liveness & deadlock freedom.

## 6. UI & Headless Visual Verification (`pkg/ui`)

- `crates/transfuse_ui` must stay **100% pure & Wasm-safe** (depend only on `transfuse_core` and `ui`; no `std.sys.Fs`/`Net`, no FFI).
- Use `ui.canvas.Ctx` (`quad_bezier`, `cubic_bezier`, `pulse`, `arc`, `ring`, `tri_solid`, `Drift`) for the pulsing peer-swarm visualizer and dual-axis ECG monitor.
- Visual verification uses `ui.SurfaceMode.Headless` + `ui.WindowHost.read_pixels` + `image.png.encode` (`--headless-render <out.png>`) and `ui.lint_contrast_pixels`.
