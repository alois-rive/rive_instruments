#!/bin/bash
# Build the wamrc that matches the pinned CLI, so `tools/rive . --aot` runs
# scripts and the audio engine compiled instead of interpreted.
#
# A master build of the CLI only accepts a wamrc built from its own WAMR
# patches; released wamrc binaries are refused. This runs the repo's own
# recipe (packages/runtime/scripting/build_wamrc_dist.sh: a static LLVM 18
# with the AArch64 and X86 backends, then wamr-compiler) inside .rive-cli/.
# cmake is fetched into .rive-cli/tools when it is not on PATH. The first run
# builds LLVM and takes a while; later runs reuse it and rebuild wamrc only
# when the WAMR patches change.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SRC="$ROOT/.rive-cli/src"
WORK="$ROOT/.rive-cli/wamrc-work"
BIN="$ROOT/.rive-cli/bin"
CMAKE_VERSION=3.30.5

if [[ ! -d "$SRC/packages/runtime/scripting" ]]; then
    echo "No pinned source at $SRC; run tools/install_cli.sh first." >&2
    exit 1
fi
WAMR_SRC="$(ls -d "$SRC"/packages/rive-cli/dependencies/bytecodealliance_wasm-micro-runtime_WAMR-* 2>/dev/null | head -1)"
if [[ -z "$WAMR_SRC" ]]; then
    echo "The patched WAMR checkout is missing; build the CLI first (tools/install_cli.sh)." >&2
    exit 1
fi

# Rebuild only when the patches change.
STAMP="$(cat "$SRC"/packages/runtime/scripting/premake5_wamr.lua \
    "$SRC"/packages/runtime/scripting/wamr_patches/* 2>/dev/null | shasum | cut -d' ' -f1)"
if [[ -x "$BIN/wamrc" && -f "$BIN/wamrc.stamp" && "$(cat "$BIN/wamrc.stamp")" == "$STAMP" ]]; then
    echo "wamrc is up to date."
    exit 0
fi

if ! command -v cmake >/dev/null; then
    TOOLS="$ROOT/.rive-cli/tools"
    case "$(uname -s)" in
    Darwin)
        CMAKE_DIR="$TOOLS/cmake-$CMAKE_VERSION-macos-universal"
        CMAKE_BIN="$CMAKE_DIR/CMake.app/Contents/bin"
        ARCHIVE="cmake-$CMAKE_VERSION-macos-universal.tar.gz"
        ;;
    Linux)
        CMAKE_DIR="$TOOLS/cmake-$CMAKE_VERSION-linux-$(uname -m)"
        CMAKE_BIN="$CMAKE_DIR/bin"
        ARCHIVE="cmake-$CMAKE_VERSION-linux-$(uname -m).tar.gz"
        ;;
    *)
        echo "Install cmake, then run this again." >&2
        exit 1
        ;;
    esac
    if [[ ! -x "$CMAKE_BIN/cmake" ]]; then
        mkdir -p "$TOOLS"
        echo "Fetching cmake $CMAKE_VERSION into $TOOLS"
        curl -fsSL "https://github.com/Kitware/CMake/releases/download/v$CMAKE_VERSION/$ARCHIVE" |
            tar -xz -C "$TOOLS"
    fi
    export PATH="$CMAKE_BIN:$PATH"
fi

bash "$SRC/packages/runtime/scripting/build_wamrc_dist.sh" "$WORK" "$WAMR_SRC"
mkdir -p "$BIN"
cp "$WORK/wamrc" "$BIN/wamrc"
echo "$STAMP" > "$BIN/wamrc.stamp"
echo "wamrc ready: $BIN/wamrc"
