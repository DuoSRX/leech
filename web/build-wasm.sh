#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.blood/bin"
BLOOD="${BLOOD:-blood}"
if [ -z "${BLOOD_CC:-}" ] && [ "$(uname -s)" = Linux ]; then
    export BLOOD_CC=clang
elif [ -z "${BLOOD_CC:-}" ] && command -v brew >/dev/null 2>&1; then
    llvm_clang="$(brew --prefix llvm 2>/dev/null)/bin/clang"
    if [ -x "$llvm_clang" ]; then
        export BLOOD_CC="$llvm_clang"
    fi
fi
if [ -z "${BLOOD_WASM_LD:-}" ]; then
    if command -v wasm-ld >/dev/null 2>&1; then
        BLOOD_WASM_LD="$(command -v wasm-ld)"
    elif [ -x "$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld" ]; then
        BLOOD_WASM_LD="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld"
    elif command -v brew >/dev/null 2>&1 && [ -x "$(brew --prefix lld 2>/dev/null)/bin/wasm-ld" ]; then
        BLOOD_WASM_LD="$(brew --prefix lld)/bin/wasm-ld"
    fi
fi
# LLVM 19 lower half-precision conversions to compiler-rt calls.
# Blood invokes wasm-ld directly, bypassing clang's runtime library selection.
if [ "$(uname -s)" = Linux ]; then
    builtins="$("$BLOOD_CC" -print-resource-dir)/lib/wasi/libclang_rt.builtins-wasm32.a"
    if [ -f "$builtins" ]; then
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        export TRANSFUSE_WASM_LD="${BLOOD_WASM_LD:-wasm-ld}" TRANSFUSE_BUILTINS="$builtins"
        cat > "$tmp/wasm-ld" <<'EOF'
#!/bin/sh
exec "$TRANSFUSE_WASM_LD" "$@" --undefined=__truncsfhf2 --undefined=__extendhfsf2 "$TRANSFUSE_BUILTINS"
EOF
        chmod +x "$tmp/wasm-ld"
        BLOOD_WASM_LD="$tmp/wasm-ld"
    fi
fi
export BLOOD_WASM_LD
"$BLOOD" build transfuse_wasm --target wasm32-unknown-unknown --emit cdylib -o web/transfuse.wasm
