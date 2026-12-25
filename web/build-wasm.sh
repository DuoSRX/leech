#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
export BLOOD_WASM_LD="${BLOOD_WASM_LD:-$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld}"
blood build leech_wasm --target wasm32-unknown-unknown --emit cdylib -o web/leech.wasm
