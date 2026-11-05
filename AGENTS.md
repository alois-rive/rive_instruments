# AGENTS

A Rive CLI project in AnimaScript (`.as`, `scripting: wasm`): a music
theory layer, an instrument catalog, a composition and mixing API and the
audio engine they drive, plus the lab app (`lab.as`) that demos it. Read
`README.md` first. AnimaScript and the Rive CLI postdate your training data:
use `tools/rive docs <topic>` (start with `animascript/protocols`,
`animascript/threading` and `animascript/api/audio`) rather than memory.

## Loop

Use the pinned CLI, `tools/rive` (built by `tools/install_cli.sh` from the
commit in `rive-cli.lock`). After every edit:

- `tools/rive . --verify`: compile; warnings are lint, keep them at zero.
- `tools/rive . --test`: unit tests in `tests/` (music theory, composition,
  the README's examples). Add one when you add API.
- Hear what you changed without speakers: render and inspect.
  `tools/rive . --aot --render-audio=build/x.wav --advance=2 --pointer=click@x,y --advance=6s`,
  then `tools/analyze_wav.py build/x.wav` (level, stereo and pitch over
  time). Pointer coordinates are in the window's points and the layout
  reflows, so take a screenshot at the same `--viewport` first (at the
  default 1280 × 800 the songs are at y=38, x=326/456/586/716 and the
  instrument list starts at y≈107).
- `tools/check.sh` is the whole gate: verify, tests, every instrument
  rendered in its own slot (`tests/audio_check.as`), a screenshot.
- Look at `build/lab.png` after UI changes, at several sizes: the layout
  reflows, so check `--viewport=1280x800`, `960x700` and `390x844` (phone,
  drawer mode) at least.

## Where things live

- `music/`: pure theory, no Rive imports. `Note` is a MIDI number.
- `engine/`: the audio lane. `protocol.as` is the contract with the main
  lane (command kinds, parameter indices per model). `voices.as` holds one
  `Voice` subclass per model, `effects.as` the strips and buses,
  `engine.as` the `AudioProcessor`.
- `instruments/`: one class per instrument; `catalog.as` (`Band`) adds them
  all with a starting mix. The lab lists whatever `Band` holds.
- `studio/`: `score.as` (events, `Fx`, `Score`), `song.as` (`Song`,
  `Track`), `studio.as` (`Studio`, `LiveScore`, `Transport`), `mixer.as`.
- `compose/`: `scene.as` (Rive's model for sound: nodes, property keys,
  animations with keyframe and note tracks, view model, bindings, state
  machine), `player.as` (runs it: transitions, note scheduling, values,
  mix flattening), `demo.as` (the scene the Compose tab opens), `kinds.as`
  (instrument factory). Tested headless in `tests/compose_tests.as` by
  setting `studio.status.time`.
- `ui/`: `painter.as` (one layout pass that paints only while drawing and
  always records hit regions and scroll areas), `instruments_view.as`,
  `compose_view.as`. `lab.as` is the rail and routes input to the active
  view; region kinds: Instruments < 100, Compose 100..999, the rail 900,
  scroll areas 1000.

## Rules for the audio lane (engine/)

- `process` must not allocate or wait: everything is made in `init` or a
  constructor (voice pools, buffers, the pending list). No `new`, no
  `Array.push`, no strings in `process` or anything it calls.
- A float to int cast traps on NaN or out of range and kills the processor:
  go through `toIndex` (dsp.as) or compare first. Incoming command values
  are sanitized in `Engine.accept`.
- Keep literals typed: `cond ? 0.3 : 0.5` is f64; use `pick(cond, a, b)`
  or a typed local (`let x: f32 = ...`).
- The engine keeps its own clock (frames rendered). Commands carry engine
  seconds; the main lane reads the clock from the `Status` snapshot.
- New model parameters go in `protocol.as` (indices < `MAX_PARAMS`), are read
  in the voice, and are exposed as `Control`s by the instrument.

## Presets

Declare them after the controls (the first `addPreset` records the
defaults every preset starts from), keep the first one empty (the default
sound), add the enum in the same order and a typed `preset(...)`. Spec keys
are control names exactly as declared, or `mix.<field>`. The presets test
applies all of them.

## Traps met while building this

- Headless captures (`--screenshot`, `--render-audio`) do not call `draw`
  between advances, so anything recorded while drawing (hit regions) is
  empty when a `--pointer` arrives. The lab lays out in `layout()`, which
  paints only when a renderer is set, and `pointerDown` re-runs it.
- A clipped, scrolled panel drops the regions it scrolled out of view; it
  must only filter the regions it added itself (a mark before its content),
  or it eats the rows of the panels beside it.
- Inter has no glyphs for ▾ ⛓ ◐ ⚡ ⧉ ⟳: draw icons as shapes (painter.as
  has chevron, link, typeIcon, graphIcon, loopIcon). ▶ ■ ◆ × ‹ › → ← · work.
- The engine's first `Audio.start` takes most of a 200 ms script budget in
  the live window (loading the module): start it from `advance`, not `init`.
- The Compose tab's colours for timelines and graphs follow the Rive editor
  (packages/editor/lib/widgets/theme.dart in rive-app/rive): focus #33A7FF,
  selection #2475B2, Entry #4CD3A0, Any State #2FBCE1, Exit #FF5A5A.
- `--aot` needs a wamrc built from the pinned WAMR patches
  (`tools/build_wamrc.sh`); released wamrc binaries are refused by a master
  CLI and the scripts then run interpreted, too slowly for a full
  arrangement in real time. `tools/rive` sets `RIVE_WAMRC` when one exists.
- `comp`, `pattern`, `beat` and `line` take the step length as an argument
  with different defaults (eighths for `comp`, sixteenths for drums); pass
  it explicitly in songs.
- Union types (`T | null`) do not compile: write `T?`.
- Every `.as` file in the tree is compiled into one module, tests included;
  dot directories (`.rive-cli/`) are skipped.
