#!/bin/sh
# Install the pinned Blood toolchain into ~/.blood with SHA-256 verification.
set -eu

BLOOD_VERSION=0.0.19
case "$(uname -m)" in
    arm64|aarch64) arch=arm64 ;;
    x86_64|amd64) arch=x86_64 ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
case "$(uname -s)-$arch" in
    Darwin-arm64)
        platform=macos-arm64
        BLOOD_SHA256=7cbb55dae59d7224e2d1fb1c6a204a4d360105c258f7a8a0e463637ced922128 ;;
    Linux-x86_64)
        platform=linux-x86_64
        BLOOD_SHA256=1ed9c1a22f26a5de04901a0cd2ac4e5dc86fc74dc1151231d30cc01f88a1b9c8 ;;
    Linux-arm64)
        platform=linux-arm64
        BLOOD_SHA256=248d179c4d42c238a05ab8508b5de2c9ee32782290532274e8056393e46d1e90 ;;
    *) echo "Unsupported Blood platform: $(uname -s)-$arch" >&2; exit 1 ;;
esac
ROOT="$HOME/.blood"
DEST="$ROOT/toolchains/v$BLOOD_VERSION"
URL="https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-$platform.tar.gz"

mkdir -p "$ROOT/bin"

if [ ! -x "$DEST/blood" ]; then
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/blood-install.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT

    archive="$tmp/blood-$BLOOD_VERSION-$platform.tar.gz"
    echo "Downloading Blood v$BLOOD_VERSION..."
    curl -fsSL "$URL" -o "$archive"
    printf '%s  %s\n' "$BLOOD_SHA256" "$archive" | case "$platform" in
        linux-*) sha256sum -c - ;;
        macos-*) shasum -a 256 -c - ;;
    esac

    mkdir -p "$tmp/unpack"
    tar -xzf "$archive" -C "$tmp/unpack"
    mkdir -p "$ROOT/toolchains"
    rm -rf "$DEST"
    mv "$tmp/unpack" "$DEST"
fi

ln -sfn "toolchains/v$BLOOD_VERSION" "$ROOT/default"
ln -sfn "../default/blood" "$ROOT/bin/blood"
if [ -x "$DEST/blood-dev" ]; then
    ln -sfn "../default/blood-dev" "$ROOT/bin/blood-dev"
fi

"$ROOT/bin/blood" --version
