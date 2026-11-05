# rive_instruments

A collection of virtual instruments for Rive, synthesized in real time with
the procedural audio API (AnimaScript `AudioProcessor`s), and an API to
compose and mix music with them by calling explicit functions:

```ts
let studio = new Studio();
let band = new Band(studio);          // 21 preconfigured instruments
studio.start();

band.piano.chord(chord("Cmaj7"), Dur.whole);
band.guitar.strumPattern(chord("G"), "D.DU.UDU");
band.synthBass.line(scale("A minor"), "1 . 1 8 . ^b7 5 .", Dur.sixteenth);
band.drums.groove(Groove.funk, 2);
band.lead.play(n("E5"), Dur.half, Velocity.f, fx().vibrato(0.3).bend(2, Dur.quarter));
```

The project is also the demo: `lab.as` is a Rive app with a rail of two
tabs. **Compose** is Rive's editor model producing sound instead of
visuals: a node tree of Mix and Instrument nodes, animations that key their
properties and play notes, a view model, bindings and a state machine.
**Instruments** lists every instrument with live controls to try any sound.

![Compose: the state machine](docs/compose_state_machine.png)

## Run it

The project is built with a **pinned Rive CLI compiled from rive-app/rive
master** (the commit in `rive-cli.lock`), because AnimaScript audio
processors postdate the released CLIs.

```bash
tools/install_cli.sh          # build the pinned CLI (+ a matching wamrc for --aot)
tools/play.sh                 # open the lab in the live window (tools/rive . --aot --optimize)
tools/check.sh                # the gate: compile, tests, audio render, screenshot
```

`tools/install_cli.sh` checks the locked commit out as a detached worktree of
a local rive-app/rive clone (`RIVE_REPO`, default `../rive`) under
`.rive-cli/src`, builds it in release and links the binary to
`.rive-cli/bin/rive`; `tools/rive` runs it. `--update` repins to the current
master first. It then runs `tools/build_wamrc.sh`, which builds the `wamrc`
that matches the pinned WAMR patches (a static LLVM 18 build: long the first
time, skipped afterwards; `--no-wamrc` skips it). A master CLI refuses the
released wamrc binaries, and without one `--aot` falls back to the
interpreter, which is too slow for the audio engine to keep up with a full
arrangement. Any released CLI new enough (1.8.0+) runs the project too:
`RIVE=rive tools/check.sh`, `rive . --aot`.

### Compose

Rive's model, mapped onto sound:

| Rive | Here |
|---|---|
| Hierarchy of nodes | **Mix** nodes (volume, pan, reverb and delay sends, mute, drive, low pass, high pass, chorus, width) holding Mix nodes and **Instrument** nodes (an instrument, its sound controls, the same mix properties) |
| Inspector | the selected node's properties, each with a key button (◆) and a bind button (link); an instrument node also picks its instrument, preset and the note it plays |
| Timeline animations | keyframed properties (hold, linear, smooth; shapes as in the editor: square, diamond, circle) plus a **Notes** row per instrument |
| View model | numbers (0..1), booleans and triggers, live-editable in the View Model panel |
| Data binding | a property follows a view model property (numbers map onto the property's range, frequencies logarithmically) |
| State machine | layers, each playing one animation state at a time; Entry, Any State and Exit; transitions with conditions on the view model, landing immediately, on the next beat, the next bar or at the end of the animation |

- **Left**: Hierarchy (+ Mix, + Inst, delete), Animations (+ and the State
  Machine row) and View Model (+ number, boolean, trigger; drag, toggle or
  fire them while playing).
- **Centre**: the toolbar (Play loops the selected animation in Timeline
  mode, runs the state machine in State Machine mode; the scene tempo), then
  the timeline (drag the ruler to scrub; click a property row to key it,
  a Notes row to add the inspector's note, drag keys and notes) or the
  graph (drag states, click a transition's handle; "+ Transition…" in a
  state's inspector, then click the target state or Exit).
- **Right**: the inspector. With an animation selected, moving a keyed
  property sets its key at the playhead (auto-key); ◆ adds or removes a key
  there. Names are edited in place (click, type, Enter).
- Space plays and stops; Delete removes the selected key or note.

The value of a property is its binding, else the animation playing on the
highest layer that keys it, else its base value. Mix nodes are flattened
onto the channel strips of the instruments under them: volumes and widths
multiply, pans and sends add, the tightest filter and the strongest drive
and chorus win, and a muted mix mutes everything below. Transitions are
quantized and always land after the notes already sent to the engine, so
nothing is ever taken back.

![Compose: the timeline](docs/compose_timeline.png)

The same model in code (`compose/scene.as`, `compose/player.as`; the demo
scene is `compose/demo.as`):

```ts
let scene = new Scene(studio);
let rhythm = scene.root.addMix("Rhythm");
let kit = new DrumKit();
let drums = rhythm.addInstrument(kit, "Drums");

let groove = scene.addAnimation("Groove", 2);        // bars
groove.write(drums);                                 // the kit writes into it...
kit.groove(Groove.funk, 2);                          // ...with its own play functions
groove.key(rhythm, Prop.lowpass, 0, 600, Interp.smooth);
groove.key(rhythm, Prop.lowpass, 8, 20000);
scene.done();

let energy = scene.viewModel.number("energy", 0.2);
scene.bind(rhythm, Prop.reverb, energy);
let layer = scene.machine.layers[0];
let a = layer.addState(scene.animations.indexOf(intro));
let b = layer.addState(scene.animations.indexOf(groove));
layer.connect(a, b).when(energy, Op.greater, 0.4).at(Quantize.bar);
layer.connect(ANY_STATE, a).when(drop, Op.equal, 1).at(Quantize.beat);

let player = new Player(scene);
player.play();                                       // then player.update() each frame
```

### Instruments

![The instrument lab](docs/lab.png)

The layout is responsive: it reflows to the window instead of scaling a
fixed design. Wide windows get a sidebar and side-by-side Sound and Mix
panels; below 860 points the instrument list moves into a drawer (the menu
button) and the panels stack. Pickers, actions, pads and song buttons wrap
into as many columns as fit, the keyboard shows as many whole octaves as fit
and takes the height left over, and taller content scrolls (wheel, trackpad
or drag). Windows larger than 1440 × 900 zoom in, up to 1.4x.

- **Instruments**: every instrument, grouped by family, with a live level
  meter. Click one to select it.
- **Pickers**: the musical context the demonstrations use: root, octave,
  chord quality, scale, degree, length, velocity and arpeggio order. Click
  the left of a picker to step back, the right to step on.
- **Play**: the instrument's own demonstrations (`Instrument.actions`), from
  the generic ones (note, chord, arpeggio, degree, scale run, diatonic
  chord) to the specific ones (strum patterns, drum grooves, organ rotary,
  acid lines, swells...).
- **Sound**: a row of preset tiles (scroll it sideways), then every
  `Control` of the instrument, live. Moving a control makes the sound
  "Custom". **Mix**: its channel strip: volume, pan, sends, drive, chorus,
  low pass, width, mute and solo.
- **Keyboard** (pads for drums): click, or slide across the keys with the
  button held to play each one in turn, or use the computer keyboard
  (`A W S E D F T G Y H U J K O L P ;`, `Z`/`X` for the octave, space plays
  the first action).
- **Tempo**: the live tempo phrases play at, next to the instrument's name.

`songs/demos.as` keeps four compositions written with the Song/Track API
(below), for code that wants a linear arrangement rather than a scene.

## The layers

```
music/        notes, intervals, chords, scales, progressions, time, rhythm
instruments/  Instrument classes: a synthesis model + a patch + play functions
studio/       Score/Track/Song (composition), Transport, Mixer, Studio
compose/      the scene model (nodes, animations, view model, state machine), its player, the demo scene
engine/       the AudioProcessor: voices, effects, mixer, scheduling (audio lane)
songs/        demo compositions on the Song API
ui/           the painter (layout, hit regions, scrolling) and the two views
lab.as        the app: the rail and input routing
tests/        unit tests (rive . --test) and an audio render check
```

Everything above `engine/` runs on the main lane and never touches audio
samples; it writes timed commands into a ring. The engine runs on the audio
thread and renders every instrument in one processor.

## Music representation (`music/`)

| Type | What it is |
|---|---|
| `Note` | a MIDI number (60 = C4, fractions are microtones). `n("C#4")`, `Note.of(PitchClass.G, 3)`, `.frequency`, `.name`, `.transpose(st)`, `.octaveUp()`, `notes("C4 E4 G4")` |
| `PitchClass`, `Interval`, `Flat` | C..B, interval sizes in semitones, flat spellings |
| `Chord` | root + quality + inversion + slash bass. `chord("F#m7b5/C")`, `Chord.of(n("D3"), ChordQuality.minor9)`, `.notes()`, `.invert(1)`, `.inOctave(3)`, `.withInterval(14)`, `.spread()`, `.drop2()`, `Chord.fromNotes(...)` (recognises inversions), `chords("C G Am F")` |
| `ChordQuality` | 27 qualities: triads, sixths, sevenths, sus, add9, 6/9, ninths, 7b9, elevenths, thirteenths |
| `Scale` / `ScaleType` | 18 scales and modes. `scale("D dorian")`, `.degree(5, 4)` (1-based; past 7 climbs octaves, 0 and below go down), `.chord(2, 4)` (diatonic seventh), `.run(1, 8)`, `.quantize(note)`, `.relative()` |
| `progression("ii7 V7 Imaj7", key)` | roman numerals: case for quality, `7`, `maj7`, `°`, `ø7`, `+`, `sus4`, `9`, `6`, and `b`/`#` (counted from the parallel major, so `bVII` is G in A minor) |
| `Dur` | durations in beats: `whole`, `half`, `quarter`, `eighth`, `sixteenth`, `dotted(d)`, `triplet(d)`, `tuplet(d, 5, 4)`, `bars(n, meter)` |
| `Tempo`, `Meter` | beats ↔ seconds; `Meter.common`, `Meter.waltz`, `Meter.compound` |
| `Velocity` | `ppp` .. `fff` as 0..1 velocities |
| `Rhythm` | step patterns `"x..x ..x. X.o."` (X accent, x hit, o ghost, . rest), `Rhythm.euclid(3, 8)` |
| `Arp`, `arpeggiate` | arpeggio orders: up, down, up-down, down-up, outside-in, pedal |
| `parseMelody` | melody notation `"E4 D4 C4:2 - G4:0.5"` (`:n` = n steps, `-` rest) |

## Instruments (`instruments/`)

Every instrument is a class on one of six synthesis models, with its own
properties (typed getters/setters backed by `Control`s the lab lists) and
its own play functions. Play functions write at the instrument's cursor and
move it on, so consecutive calls form a phrase; `rest(beats)` and
`at(beat)` move the cursor yourself.

Shared by every pitched instrument (`Melodic`): `play(note, length,
velocity, fx)`, `together(notes)`, `chord(chord)`, `arpeggio(chord, order,
step, cycles)`, `roll(chord)` (rolled), `melody("...", step)`,
`degree(scale, degree, octave)`, `run(scale, from, to)`, `comp(chord,
"x..x..x.")` (rhythmic chords), `press(midi)` / `release(id)` (held notes),
`automate(param, value)`.

| Instrument | Model | Its own API |
|---|---|---|
| `GrandPiano` | modal (two detuned strings per partial, inharmonicity, hammer noise) | `pedal(down)`, `octaves(note)`, `stride(bass, chord)`; `hammer`, `sustain` |
| `ElectricPiano` | FM, tine modulator, autopan tremolo | `stab(chord)`; `bark`, `tremolo` |
| `Organ` | nine drawbars, percussion, click, rotary | `registration("888000000")`, `rotary(fast)`, `glissando(from, to)` |
| `Marimba`, `SteelPan` | modal bars | `tremolo(note, length, rate)` (rolls); `mallet` |
| `Vibraphone` | modal + motor tremolo + pedal | `motor(on, speed)`, `pedal(down)` |
| `Glockenspiel` | modal steel bars | `sparkle(scale)` |
| `TubularBells` | modal bell partials (hum, tierce, quint, nominal) | `toll(note, times)`, `peal(scale, bells, rounds)` (change ringing) |
| `Kalimba` | modal tines | `thumbs(chord)` (alternating, panned) |
| `CrystalBell` | FM, inharmonic ratio | — |
| `AcousticGuitar` | Karplus-Strong string | `strum(chord, Strum.down/up, length, velocity, spread)`, `strumPattern(chord, "D.DU.UDU")`, `pick(chord, "0 3 2 3")` (fingerpicking), `voicing(chord)`; `brightness`, `palmMute` |
| `Harp` | Karplus-Strong, centre plucked | `glissando(scale, fromDegree, toDegree, length)` |
| `FingerBass` | Karplus-Strong, low | `root(chord)`, `groove(chord, "x..xo.x.")`, `line(scale, "1 . 5 8")`, `walk(chords)` (walking bass) |
| `SynthBass` | subtractive, mono, glide | `line(scale, "1 . b3 ~ ^5")` (degrees, `~` hold, `^` slide), `slide(from, to)`, `sweep(fromHz, toHz, length)`; `cutoff`, `resonance` |
| `Lead` | subtractive, mono, glide | `bendNote(note, semitones)`, `slide(from, to)`, `trill(note)`, per-note `fx()` |
| `Pad` | subtractive, unison saws, slow filter | `hold(chord, bars)`, `sweep(...)` |
| `Strings` | subtractive ensemble | `pizzicato(note)`, `tremolo(chord)`, `swell(chord)` |
| `Brass` | subtractive, filter "bite" | `stab(chord)`, `swell(note)`, `fall(note)` |
| `Flute` | sine/triangle + breath noise | `trill(note)`, `grace(note)` |
| `DrumKit`, `DrumMachine` | drum synth, 15 pieces | `hit(Piece.snare)`, `flam(piece)`, `pattern(piece, "x..x")`, `beat("kick: x... snare: ..x. hat: xxxx")`, `groove(Groove.funk, bars)`, `fill(length)`, `roll(piece, length)`, `swing`; `tune` |

Drum `hit` and `pattern` layer at the cursor without moving it; `beat`,
`groove`, `fill` and `roll` move it on. Grooves: `rock`, `funk`, `bossa`,
`house`, `halfTime`, `shuffle`, `reggae`, `waltz`.

### Presets

Every instrument has named presets: well-known starting points such as
`PianoPreset.honkyTonk`, `ElectricPianoPreset.wurly`, `OrganPreset.gospel`,
`SynthBassPreset.acid`, `LeadPreset.chiptune`, `GuitarPreset.nylon` or
`DrumPreset.tr808`. Each instrument has its own enum and a typed `preset`:

```ts
band.piano.preset(PianoPreset.felt);
band.synthBass.preset(SynthBassPreset.acid);
band.drums.preset(DrumPreset.tr909);          // both drum instruments share the kits
band.organ.presets[2].name;                   // "Rock"; `applyPreset(i)` by index
band.lead.presetName;                         // "Custom" once a control moved by hand
```

| Instrument | Enum | Presets |
|---|---|---|
| Grand Piano | `PianoPreset` | concertGrand, brightPop, upright, honkyTonk, felt, ballad |
| Electric Piano | `ElectricPianoPreset` | tine, suitcase, dxBallad, wurly, lofi |
| Organ | `OrganPreset` | jazz, gospel, rock, ballad, flute, bright |
| Marimba | `MarimbaPreset` | concert, yarn, hard, xylophone |
| Vibraphone | `VibraphonePreset` | classic, noMotor, fastMotor, dampened, coolJazz |
| Glockenspiel | `GlockenspielPreset` | orchestral, musicBox, toy |
| Tubular Bells | `TubularBellsPreset` | orchestral, churchBell, handBell |
| Kalimba | `KalimbaPreset` | kalimba, mbira, softThumbs |
| Steel Pan | `SteelPanPreset` | tenor, mellow, bright |
| Crystal Bell | `CrystalBellPreset` | glass, fmBell, tines, gong |
| Acoustic Guitar | `GuitarPreset` | steelString, nylon, jangle, palmMuted, banjo |
| Harp | `HarpPreset` | concert, celtic, koto |
| Finger Bass | `FingerBassPreset` | fingered, picked, muted, upright |
| Strings | `StringsPreset` | ensemble, chamber, cinematic, staccato, darkCellos |
| Synth Bass | `SynthBassPreset` | analog, acid, sub, square, pluck |
| Lead | `LeadPreset` | squareLead, sawLead, whistle, screamer, chiptune |
| Pad | `PadPreset` | warm, glass, darkDrone, sweep, airy |
| Brass | `BrassPreset` | section, softHorns, stabs, eighties |
| Flute | `FlutePreset` | concert, breathy, panFlute, piccolo |
| Drum Kit, Drum Machine | `DrumPreset` | studio, jazz, rock, lofi, tr808, tr909, trap |

A preset is a spec over the instrument's controls, plus optional channel
strip values: `addPreset("Felt", "Muted, intimate", "Hammer=0.08;
Damping=2.4; mix.lowpass=3500")`. Applying one first resets every control to
the instrument's defaults (the first preset), so presets don't leak into
each other; strip values the spec leaves out are kept. A test applies every
preset of every instrument, so a misspelled control name fails `--test`.

Per-note expression goes through `fx()`: `.vibrato(depth)`,
`.bend(semitones, beats)`, `.pan(offset)`, `.bright(amount)`,
`.slideFrom(note)`, `.articulate(Articulation.pizzicato | swell)`.

`Band` (instruments/catalog.as) adds all of them to a studio with a
starting mix. Instruments work on their own too: `studio.add(new Harp())`.

### Writing a new instrument

Extend `Melodic` (or `Instrument`), pick a model, set its patch with
`set(param, value)`, declare the knobs with `control(name, param, min, max,
value)` / `choice(...)`, then its presets with `addPreset(...)` (the first
is the default sound) and a typed `preset(MyPreset)`, add methods that write notes with `note(midi,
length, velocity, fx, extra, offset)` and move `score.cursor`, list lab
demonstrations in `actions` and run them in `perform`. Add it to `Band` and
it shows up in the lab and in the audio check.

## Composing (`studio/`)

```ts
let song = new Song("Evening", 92);          // tempo, Meter.common by default
song.loop = true;

song.track(band.electricPiano);              // the EP now writes into its track
let changes = chords("Gm9 C9 Fmaj9 Dm9", 3);
for (let i = 0; i < changes.length; i++) {
    band.electricPiano.comp(changes[i], "x..x..x...x.x...", Dur.sixteenth);   // a bar each
}

let drums = song.track(band.drums);
band.drums.beat("kick: x.....x...x..... snare: ....x.......x... hat: x.x.x.x.x.x.x.x.");
drums.repeat(3);                             // the bar three more times

song.track(band.vibraphone, 5);              // from bar 5
band.vibraphone.melody("D5:1.5 C5:0.5 A4 G4 | F4:3");

studio.transport.play(song);                 // instruments go back to live playing
```

- `Song(name, bpm, meter)`: `track(instrument, bar)`, `bars(n)`, `duration`,
  `loop`, `finish()`.
- `Track`: `bar(n)`, `repeat(times)` (what was written since the last
  `bar`), `events`, `end`.
- `Transport`: `play(song)`, `stop()`, `position` (beats), `progress`,
  `playing`. Events go to the engine 0.3 s ahead, stamped with the engine
  clock, so timing is sample accurate whatever the frame rate.
- Live: without a song, an instrument plays "now". Its cursor snaps to the
  engine clock when it falls behind, so a phrase written in one go plays
  with its own rhythm (`studio.tempo` sets the live tempo).

## Mixing

```ts
band.pad.mixer.reverb = 0.4;                 // per instrument channel strip
band.synthBass.mixer.drive = 0.3;
band.strings.mixer.width = 1.5;
band.drums.mixer.solo = true;
studio.mixer.reverb.size = 0.85;             // shared buses
studio.mixer.delay.sync(song.tempo, Dur.dotted(Dur.eighth));
studio.mixer.master.volume = 0.9;
```

Strip: `volume`, `pan`, `reverb` and `delay` sends, `drive`, `lowpass`,
`highpass`, `chorus`, `width`, `mute`, `solo`. Buses: a Freeverb reverb
(`size`, `damping`, `level`, `width`) and a ping-pong delay (`time`,
`feedback`, `tone`, `pingPong`, `level`). Master: `volume`, limiter
`ceiling`. Only changed values are sent, once per frame.

## The engine (`engine/`)

One `AudioProcessor` (`Engine`) plays everything, started by
`Studio.start()` with an `EngineLink`: a ring of `Cmd` records (notes, note
offs, parameters, mixer and bus changes, each stamped with an engine time)
and a `Status` snapshot it publishes every block (clock, voices, peaks,
per-channel levels).

- Commands wait in a fixed pending list and run on their exact sample: the
  block is split where they land. A note with a length schedules its own
  note off.
- Six fixed voice pools, one per model (subtractive, FM, Karplus-Strong,
  organ, modal, drums), all made in `init`, so nothing allocates on the audio
  thread. Mono patches glide legato; voices are stolen quietest-released
  first.
- Each of 24 channels has a strip (drive, filters, chorus, width, pan) and
  sends to the delay and reverb buses; the master has a limiter.
- The engine sleeps when nothing sounds and every tail has died out.

The clock is the engine's own frame count, so scheduling behaves the same in
the live window, in `--render-audio` and in a browser's audio worklet.

## Testing

```bash
tools/rive . --test                       # unit tests: music theory, composition, README examples
tools/check.sh                            # + audio render of every instrument + screenshot
tools/rive . --aot --render-audio=build/x.wav --advance=2 --pointer=click@523,34 --advance=10s
tools/analyze_wav.py build/x.wav          # level, stereo and pitch over time
```

`--render-audio` is deterministic (AOT and interpreted renders are bit
identical), so a render is a reference. `tests/audio_check.as` gives each
instrument a bar; `analyze_wav.py --slots` fails on a silent one and prints
each slot's pitch.
