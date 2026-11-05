#!/bin/bash
# Opens the instrument lab in the live window. Extra flags pass through.
#
# The audio engine renders every instrument on the audio thread, so scripts
# run compiled (--aot, with the wamrc tools/build_wamrc.sh builds) and
# without debugger probes (--optimize). Interpreted, the heaviest demo song
# takes about 40% of a core; without a wamrc the window still plays, with a
# bigger audio buffer for headroom.
cd "$(dirname "$0")/.."
FLAGS=(--aot --optimize)
if [[ -z "${RIVE_WAMRC:-}" && ! -x .rive-cli/bin/wamrc ]]; then
    echo "No wamrc for the pinned CLI yet (tools/build_wamrc.sh): scripts run interpreted." >&2
    FLAGS+=(--audio-buffer=1024)
fi
exec tools/rive . "${FLAGS[@]}" "$@"
