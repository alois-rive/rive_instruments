#!/bin/bash
# Build the pinned Rive CLI this project is developed against.
#
#   tools/install_cli.sh              build the commit in rive-cli.lock
#   tools/install_cli.sh --update     repin to rive-app/rive master, then build
#   tools/install_cli.sh --no-wamrc   skip the matching wamrc (no --aot)
#
# The CLI is built from a detached git worktree of a local rive-app/rive clone
# (RIVE_REPO, default ../rive) at .rive-cli/src, so the clone's own checkout is
# left alone. The binary lands at .rive-cli/bin/rive; run it through tools/rive.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
RIVE_REPO="${RIVE_REPO:-$ROOT/../rive}"
SRC="$ROOT/.rive-cli/src"
BIN="$ROOT/.rive-cli/bin"

if [[ ! -d "$RIVE_REPO/.git" && ! -f "$RIVE_REPO/.git" ]]; then
    echo "No rive-app/rive clone at $RIVE_REPO (set RIVE_REPO)." >&2
    exit 1
fi

git -C "$RIVE_REPO" fetch --quiet origin master
UPDATE=
WAMRC=1
for arg in "$@"; do
    case $arg in
    --update) UPDATE=1 ;;
    --no-wamrc) WAMRC= ;;
    *) echo "unknown option $arg" >&2; exit 1 ;;
    esac
done
if [[ -n $UPDATE ]]; then
    git -C "$RIVE_REPO" rev-parse origin/master > rive-cli.lock
fi
COMMIT="$(tr -d '[:space:]' < rive-cli.lock)"

if [[ ! -e "$SRC/.git" ]]; then
    git -C "$RIVE_REPO" worktree add --detach "$SRC" "$COMMIT"
else
    git -C "$SRC" checkout --quiet --detach "$COMMIT"
fi

"$SRC/packages/rive-cli/build.sh" release
mkdir -p "$BIN"
ln -sf "$SRC/packages/rive-cli/out/release/rive" "$BIN/rive"
"$BIN/rive" --version
echo "Pinned CLI ready: tools/rive (rive-app/rive@${COMMIT:0:10})"

# The audio engine needs compiled scripts to play in real time.
if [[ -n $WAMRC ]]; then
    "$ROOT/tools/build_wamrc.sh"
fi
