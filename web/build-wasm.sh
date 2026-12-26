#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
if [ -z "${BLOOD_CC:-}" ] && command -v brew >/dev/null 2>&1; then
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
export BLOOD_WASM_LD
blood build leech_wasm --target wasm32-unknown-unknown --emit cdylib -o web/leech.wasm
