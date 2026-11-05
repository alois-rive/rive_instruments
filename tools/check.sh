#!/bin/bash
# The whole gate: compile, unit tests, an audio render of every instrument
# (each must sound in its slot), and a screenshot of the lab.
set -euo pipefail
cd "$(dirname "$0")/.."
RIVE="${RIVE:-tools/rive}"
mkdir -p build

"$RIVE" . --verify
"$RIVE" . --test

# Every instrument, one bar each (see tests/audio_check.as).
count=$(grep -c "studio.add(new" instruments/catalog.as)
"$RIVE" . --aot --quiet --artboard=tests/audio_check --render-audio=build/check.wav \
    --advance=$((count * 2 + 1))s
python3 tools/analyze_wav.py build/check.wav --slots "$count" --slot 2

"$RIVE" . --aot --quiet --screenshot=build/lab.png --advance=10
echo "check passed: build/check.wav, build/lab.png"
