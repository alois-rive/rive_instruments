// The instrument base classes.
//
// An `Instrument` is a synthesis model (see engine/protocol.as) with a
// patch of parameters and a set of named `Control`s over them. Its play
// functions write events at the cursor of its current score and move the
// cursor on, so consecutive calls form a phrase:
//
//   piano.play(n("C4"), Dur.quarter);
//   piano.play(n("E4"), Dur.quarter);       // a quarter later
//   piano.chord(chord("G7"), Dur.half);     // then a chord
//
// Live (the default), "now" is wherever the cursor has fallen behind to;
// inside a song the cursor is the track's position.

import { Cmd, CmdKind, EngineLink, MAX_PARAMS } from "../engine/protocol";
import { Event, EventKind, Fx, Score } from "../studio/score";
import { ChannelStrip } from "../studio/mixer";
import { Note, PitchClass, pitchClassName } from "../music/pitch";
import { Chord, ChordQuality, qualitySuffix } from "../music/chord";
import { Scale, ScaleType } from "../music/scale";
import { Dur, Rhythm, Velocity } from "../music/time";
import { Arp, arpeggiate, parseMelody } from "../music/phrase";
import { formatFixed } from "rive/format";

// A named, ranged handle on one aspect of an instrument, for code and UI
// alike. `param` is the engine parameter it writes, or -1 when the
// instrument maps it itself (`Instrument.onControl`).
export class Control {
    name: string;
    min: f64;
    max: f64;
    value: f64;
    step: f64 = 0;
    unit: string = "";
    param: i32 = -1;
    // Discrete choices, shown by name; value is the index.
    options: Array<string>? = null;

    constructor(name: string, min: f64, max: f64, value: f64) {
        this.name = name;
        this.min = min;
        this.max = max;
        this.value = value;
    }

    get normalized(): f64 {
        if (this.max == this.min) return 0;
        return (this.value - this.min) / (this.max - this.min);
    }

    clamp(value: f64): f64 {
        let v = Math.min(Math.max(value, this.min), this.max);
        if (this.step > 0) v = this.min + Math.round((v - this.min) / this.step) * this.step;
        return v;
    }

    // The value as text: an option's name, or the number and unit.
    get display(): string {
        let options = this.options;
        if (options != null) {
            let i = <i32>Math.round(this.value);
            return i >= 0 && i < options.length ? options[i] : "?";
        }
        let digits = this.step >= 1 ? 0 : Math.abs(this.max - this.min) >= 100 ? 0 : 2;
        let text = formatFixed(this.value, digits);
        return this.unit.length > 0 ? text + " " + this.unit : text;
    }
}

// A named sound: control values (and optionally channel strip values) given
// as a spec, "Hammer=0.3; Sustain=4; mix.reverb=0.35". Controls the spec
// leaves out go back to the instrument's defaults; strip values it leaves
// out are kept.
export class Preset {
    name: string;
    summary: string;
    spec: string;

    constructor(name: string, summary: string, spec: string) {
        this.name = name;
        this.summary = summary;
        this.spec = spec;
    }
}

const MIX_KEYS: StaticArray<string> = [
    "volume", "pan", "reverb", "delay", "mute", "drive", "lowpass", "highpass", "chorus", "width",
];

// What the lab's pickers hold, handed to `Instrument.perform`.
export class PlayContext {
    root: PitchClass = PitchClass.C;
    octave: i32 = 4;
    quality: ChordQuality = ChordQuality.major;
    scaleType: ScaleType = ScaleType.major;
    degree: i32 = 1;
    length: f64 = Dur.quarter;
    velocity: f64 = Velocity.mf;
    arp: Arp = Arp.up;

    note(): Note {
        return Note.of(this.root, this.octave);
    }

    chord(): Chord {
        return Chord.of(this.note(), this.quality);
    }

    scale(): Scale {
        return Scale.of(this.root, this.scaleType);
    }

    degreeNote(): Note {
        return this.scale().degree(this.degree, this.octave);
    }

    chordName(): string {
        return pitchClassName(this.root) + qualitySuffix(this.quality);
    }
}

// Drops everything: the score of an instrument not yet in a studio.
class Nowhere extends Score {
    override write(channel: i32, event: Event): i32 {
        return -1;
    }
}

export abstract class Instrument {
    name: string;
    family: string;
    summary: string = "";
    model: i32;
    params: StaticArray<f32> = new StaticArray<f32>(MAX_PARAMS);
    dirty: StaticArray<bool> = new StaticArray<bool>(MAX_PARAMS);
    modelSent: bool = false;
    controls: Array<Control> = new Array<Control>();
    // Named sounds, applied with `applyPreset` (or each instrument's typed
    // `preset(...)`). The first is the instrument's own default sound.
    presets: Array<Preset> = new Array<Preset>();
    // The preset in use, or -1 once a control has been moved by hand.
    activePreset: i32 = -1;
    defaults: Array<f64> = new Array<f64>();
    applying: bool = false;
    // Demonstrations the lab offers, run by `perform`.
    actions: Array<string> = new Array<string>();
    channel: i32 = -1;
    strip: ChannelStrip? = null;
    // Where play functions write: the live score, or a song's track.
    score: Score;
    live: Score;

    constructor(name: string, family: string, model: i32) {
        this.name = name;
        this.family = family;
        this.model = model;
        let nowhere = new Nowhere();
        this.score = nowhere;
        this.live = nowhere;
        for (let i = 0; i < MAX_PARAMS; i++) this.dirty[i] = true;
    }

    // --- Patch ---------------------------------------------------------------

    set(param: i32, value: f64): void {
        if (param < 0 || param >= MAX_PARAMS) return;
        let v = <f32>value;
        if (this.params[param] != v) {
            this.params[param] = v;
            this.dirty[param] = true;
        }
    }

    get(param: i32): f64 {
        return <f64>this.params[param];
    }

    // Declares a control over an engine parameter and applies its value.
    control(name: string, param: i32, min: f64, max: f64, value: f64, unit: string = ""): Control {
        let c = new Control(name, min, max, value);
        c.param = param;
        c.unit = unit;
        this.controls.push(c);
        this.set(param, value);
        return c;
    }

    // A control with named choices; its value is the choice's index.
    choice(name: string, param: i32, options: Array<string>, value: i32): Control {
        let c = new Control(name, 0, <f64>(options.length - 1), <f64>value);
        c.step = 1;
        c.param = param;
        c.options = options;
        this.controls.push(c);
        if (param >= 0) this.set(param, <f64>value);
        return c;
    }

    // A control the instrument maps itself in `onControl`.
    custom(name: string, min: f64, max: f64, value: f64, unit: string = ""): Control {
        let c = new Control(name, min, max, value);
        c.unit = unit;
        this.controls.push(c);
        return c;
    }

    setControl(c: Control, value: f64): void {
        if (!this.applying) this.activePreset = -1;
        c.value = c.clamp(value);
        if (c.param >= 0) {
            this.set(c.param, c.value);
        } else {
            this.onControl(c, c.value);
        }
    }

    findControl(name: string): Control? {
        for (let i = 0; i < this.controls.length; i++) {
            if (this.controls[i].name == name) return this.controls[i];
        }
        return null;
    }

    onControl(c: Control, value: f64): void {}

    // Declares a preset. The first call also records the current control
    // values as the defaults every preset starts from, so declare presets
    // after the controls.
    addPreset(name: string, summary: string, spec: string): void {
        if (this.presets.length == 0) {
            for (let i = 0; i < this.controls.length; i++) this.defaults.push(this.controls[i].value);
            this.activePreset = 0;
        }
        this.presets.push(new Preset(name, summary, spec));
    }

    // Applies preset `index`: defaults first, then the preset's values.
    applyPreset(index: i32): void {
        if (index < 0 || index >= this.presets.length) return;
        this.applying = true;
        for (let i = 0; i < this.controls.length && i < this.defaults.length; i++) {
            this.setControl(this.controls[i], this.defaults[i]);
        }
        let entries = this.presets[index].spec.split(";");
        for (let i = 0; i < entries.length; i++) {
            let entry = entries[i].trim();
            if (entry.length == 0) continue;
            let eq = entry.indexOf("=");
            if (eq < 0) throw new Error("bad preset entry '" + entry + "' in " + this.name);
            let key = entry.substring(0, eq).trim();
            let value = parseFloat(entry.substring(eq + 1).trim());
            if (isNaN(value)) throw new Error("bad preset value '" + entry + "' in " + this.name);
            if (key.startsWith("mix.")) {
                this.applyMix(key.substring(4), value);
                continue;
            }
            let control = this.findControl(key);
            if (control == null) throw new Error("no control '" + key + "' on " + this.name);
            this.setControl(control, value);
        }
        this.applying = false;
        this.activePreset = index;
    }

    applyMix(key: string, value: f64): void {
        let field = -1;
        for (let i = 0; i < MIX_KEYS.length; i++) {
            if (MIX_KEYS[i] == key) field = i;
        }
        if (field < 0) throw new Error("no mixer value '" + key + "' (preset of " + this.name + ")");
        let strip = this.strip;
        if (strip != null) strip.setField(field, value);
    }

    get presetName(): string {
        return this.activePreset >= 0 ? this.presets[this.activePreset].name : "Custom";
    }

    // Sends the model and changed parameters to the engine.
    flush(link: EngineLink): void {
        if (this.channel < 0) return;
        if (!this.modelSent) {
            this.modelSent = true;
            let cmd = new Cmd();
            cmd.kind = CmdKind.model;
            cmd.channel = this.channel;
            cmd.id = this.model;
            link.commands.send(cmd);
        }
        for (let i = 0; i < MAX_PARAMS; i++) {
            if (!this.dirty[i]) continue;
            this.dirty[i] = false;
            let cmd = new Cmd();
            cmd.kind = CmdKind.param;
            cmd.channel = this.channel;
            cmd.id = i;
            cmd.a = this.params[i];
            link.commands.send(cmd);
        }
    }

    // Makes the next flush send everything again.
    resend(): void {
        this.modelSent = false;
        for (let i = 0; i < MAX_PARAMS; i++) this.dirty[i] = true;
    }

    get mixer(): ChannelStrip {
        let strip = this.strip;
        if (strip == null) throw new Error(this.name + " is not in a studio yet");
        return strip;
    }

    // --- Time ----------------------------------------------------------------

    // Moves this instrument's cursor on without playing.
    rest(beats: f64): void {
        this.score.sync();
        this.score.cursor += beats;
    }

    // Moves the cursor to a beat of the current score.
    at(beat: f64): void {
        this.score.cursor = beat;
    }

    get cursor(): f64 {
        return this.score.cursor;
    }

    // --- Writing events ------------------------------------------------------

    // Writes one note `offset` beats after the cursor, without moving it.
    // Returns the live note id (or -1 inside a song).
    note(midi: f64, length: f64, velocity: f64, effects: Fx? = null, extra: i32 = 0, offset: f64 = 0): i32 {
        let e = new Event();
        e.kind = EventKind.note;
        e.beat = this.score.cursor + offset;
        e.length = length;
        e.midi = midi;
        e.velocity = velocity;
        e.applyFx(effects);
        if (extra != 0) e.extra = extra;
        return this.score.write(this.channel, e);
    }

    // Changes an engine parameter at the cursor (automation).
    automate(param: i32, value: f64, offset: f64 = 0): void {
        this.score.sync();
        let e = new Event();
        e.kind = EventKind.param;
        e.beat = this.score.cursor + offset;
        e.param = param;
        e.value = value;
        this.params[param] = <f32>value;
        this.score.write(this.channel, e);
    }

    // Starts a note that holds until `release(id)`: for live keyboards.
    press(midi: f64, velocity: f64 = Velocity.mf, effects: Fx? = null, extra: i32 = 0): i32 {
        this.score.sync();
        let e = new Event();
        e.kind = EventKind.note;
        e.beat = this.score.cursor;
        e.length = 0;
        e.midi = midi;
        e.velocity = velocity;
        e.applyFx(effects);
        if (extra != 0) e.extra = extra;
        e.hold = true;
        return this.score.write(this.channel, e);
    }

    release(id: i32): void {
        this.score.release(this.channel, id);
    }

    // The lab's demonstrations; `actions[i]` names action i.
    perform(action: i32, context: PlayContext): void {}

    // What a key of the lab's keyboard plays (pitched instruments play the
    // key, drums map it to a piece).
    pressKey(midi: f64, velocity: f64): i32 {
        return this.press(midi, velocity);
    }
}

// An instrument with pitches: notes, chords, arpeggios, melodies, scales.
export abstract class Melodic extends Instrument {
    // One note, then the cursor moves on by `length`.
    play(note: Note, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.score.sync();
        this.note(note.midi, length, velocity, effects);
        this.score.cursor += length;
    }

    // Several notes at once (no chord symbol needed).
    together(notes: Array<Note>, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.score.sync();
        for (let i = 0; i < notes.length; i++) {
            this.note(notes[i].midi, length, velocity, effects);
        }
        this.score.cursor += length;
    }

    // A chord, all notes struck together.
    chord(chord: Chord, length: f64 = Dur.whole, velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.together(chord.notes(), length, velocity, effects);
    }

    // A chord broken over time: `step` beats per note, `cycles` times.
    arpeggio(chord: Chord, order: Arp = Arp.up, step: f64 = Dur.eighth, cycles: i32 = 1,
             velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.score.sync();
        let sequence = arpeggiate(chord.notes(), order);
        for (let c = 0; c < cycles; c++) {
            for (let i = 0; i < sequence.length; i++) {
                this.note(sequence[i].midi, step * 0.95, velocity * (i == 0 ? 1 : 0.85), effects);
                this.score.cursor += step;
            }
        }
    }

    // A chord "rolled" upwards: each note `spread` beats after the last, all
    // ending together.
    roll(chord: Chord, length: f64 = Dur.whole, spread: f64 = 0.06, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let notes = chord.notes();
        for (let i = 0; i < notes.length; i++) {
            let offset = spread * <f64>i;
            this.note(notes[i].midi, Math.max(0.05, length - offset), velocity, null, 0, offset);
        }
        this.score.cursor += length;
    }

    // Melody notation (see music/phrase.as): "E4 D4 C4 D4 E4 E4 E4:2", each
    // step `step` beats long.
    melody(text: string, step: f64 = Dur.quarter, velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.score.sync();
        let steps = parseMelody(text);
        for (let i = 0; i < steps.length; i++) {
            let s = steps[i];
            let length = s.length * step;
            let note = s.note;
            if (note != null) {
                this.note(note.midi, length * 0.98, velocity, effects);
            }
            this.score.cursor += length;
        }
    }

    // A scale degree (1-based, see `Scale.degree`).
    degree(scale: Scale, degree: i32, octave: i32 = 4, length: f64 = Dur.quarter,
           velocity: f64 = Velocity.mf, effects: Fx? = null): void {
        this.play(scale.degree(degree, octave), length, velocity, effects);
    }

    // A run along a scale between two degrees, `step` beats per note.
    run(scale: Scale, fromDegree: i32, toDegree: i32, octave: i32 = 4, step: f64 = Dur.sixteenth,
        velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let notes = scale.run(fromDegree, toDegree, octave);
        for (let i = 0; i < notes.length; i++) {
            this.note(notes[i].midi, step * 1.1, velocity);
            this.score.cursor += step;
        }
    }

    // A chord rhythm: the chord on every hit of a step pattern ("x.x.x..x").
    comp(chord: Chord, pattern: string, step: f64 = Dur.eighth, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let rhythm = Rhythm.parse(pattern);
        let notes = chord.notes();
        for (let i = 0; i < rhythm.steps.length; i++) {
            let hit = rhythm.steps[i];
            if (hit > 0) {
                for (let k = 0; k < notes.length; k++) {
                    this.note(notes[k].midi, step * 0.8, velocity * hit);
                }
            }
            this.score.cursor += step;
        }
    }

    // The lab's common demonstrations for pitched instruments.
    performMelodic(action: string, context: PlayContext): bool {
        let length = context.length;
        let velocity = context.velocity;
        if (action == "Note") {
            this.play(context.note(), length, velocity);
        } else if (action == "Chord") {
            this.chord(context.chord(), Math.max(length, Dur.half), velocity);
        } else if (action == "Arpeggio") {
            this.arpeggio(context.chord(), context.arp, Math.min(length, Dur.eighth), 2, velocity);
        } else if (action == "Degree") {
            this.play(context.degreeNote(), length, velocity);
        } else if (action == "Scale run") {
            let size = context.scale().size;
            this.run(context.scale(), 1, size + 1, context.octave, Math.min(length, Dur.eighth), velocity);
        } else if (action == "Diatonic chord") {
            this.chord(context.scale().chord(context.degree, 4, context.octave), Math.max(length, Dur.half), velocity);
        } else if (action == "Rolled chord") {
            this.roll(context.chord(), Math.max(length, Dur.half), 0.08, velocity);
        } else {
            return false;
        }
        return true;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        this.performMelodic(this.actions[action], context);
    }
}

// The actions every pitched instrument offers in the lab.
export function melodicActions(): Array<string> {
    let out = new Array<string>();
    out.push("Note");
    out.push("Chord");
    out.push("Arpeggio");
    out.push("Degree");
    out.push("Scale run");
    out.push("Diatonic chord");
    return out;
}
