// Strings: plucked (guitar, harp, bass on the Karplus-Strong model) and
// bowed (an ensemble on the subtractive model).

import { Control, Melodic, PlayContext, melodicActions } from "./instrument";
import { Articulation, Model, P, PluckP, SubP, Wave } from "../engine/protocol";
import { Note } from "../music/pitch";
import { Chord } from "../music/chord";
import { Scale, progression } from "../music/scale";
import { Dur, Velocity } from "../music/time";
import { Fx } from "../studio/score";

// Lowest note of a standard-tuned guitar (E2).
const GUITAR_LOW: f64 = 40;

export enum Strum {
    down,
    up,
}

// A plucked string: the shared patch of guitar, harp and bass.
export abstract class Plucked extends Melodic {
    cBrightness: Control;
    cSustain: Control;
    cPick: Control;
    cBody: Control;
    cMute: Control;

    constructor(name: string, family: string, brightness: f64, sustain: f64, pick: f64, body: f64) {
        super(name, family, Model.pluck);
        this.set(P.gain, 0.8);
        this.set(P.velocity, 0.6);
        this.set(P.release, 0.12);
        this.cBrightness = this.control("Brightness", PluckP.brightness, 0, 1, brightness);
        this.cSustain = this.control("Sustain", PluckP.sustainTime, 0.2, 10, sustain, "s");
        this.cPick = this.control("Pick position", PluckP.pickPosition, 0.04, 0.5, pick);
        this.cBody = this.control("Body tone", PluckP.body, 400, 12000, body, "Hz");
        this.cMute = this.control("Palm mute", PluckP.mute, 0, 1, 0);
        this.actions = melodicActions();
    }

    get brightness(): f64 { return this.cBrightness.value; }
    set brightness(value: f64) { this.setControl(this.cBrightness, value); }

    // 0 lets strings ring, 1 deadens them against the palm.
    get palmMute(): f64 { return this.cMute.value; }
    set palmMute(value: f64) { this.setControl(this.cMute, value); }
}

export enum GuitarPreset {
    steelString,
    nylon,
    jangle,
    palmMuted,
    banjo,
}

export class AcousticGuitar extends Plucked {
    constructor() {
        super("Acoustic Guitar", "Plucked", 0.55, 3.5, 0.17, 5200);
        this.summary = "Steel-string guitar: strums with direction and speed, strum patterns, fingerpicking.";
        this.addPreset("Steel String", "Bright dreadnought", "");
        this.addPreset("Nylon", "Soft classical guitar", "Brightness=0.28; Pick position=0.26; Body tone=2800; Sustain=3");
        this.addPreset("Jangle", "Sparkly, twelve-string feel", "Brightness=0.85; Pick position=0.1; Body tone=9000; mix.chorus=0.35");
        this.addPreset("Palm Muted", "Chunky and short", "Palm mute=0.75; Brightness=0.45");
        this.addPreset("Banjo", "Twangy and quick", "Brightness=0.95; Sustain=1.1; Pick position=0.07; Body tone=10000");
        this.actions.push("Strum down");
        this.actions.push("Strum up");
        this.actions.push("Strum pattern");
        this.actions.push("Fingerpick");
    }

    preset(preset: GuitarPreset): void {
        this.applyPreset(<i32>preset);
    }

    // The chord as a guitar would hold it: a bass note in the low strings
    // and up to five chord tones above, between E2 and E5.
    voicing(chord: Chord): Array<Note> {
        let rootPc = <i32>chord.root.pitchClass;
        let bassMidi = <f64>(rootPc + 36);
        while (bassMidi < GUITAR_LOW) bassMidi += 12;
        let bass = chord.bass;
        if (bass != null) {
            bassMidi = <f64>(<i32>bass.pitchClass + 36);
            while (bassMidi < GUITAR_LOW) bassMidi += 12;
        }
        let out = new Array<Note>();
        out.push(new Note(bassMidi));
        // Chord tones stacked upwards from just above the bass.
        let tones = chord.intervals;
        let last = bassMidi;
        let index = 1;
        while (out.length < 6) {
            let interval = tones[index % tones.length];
            let candidate = <f64>(rootPc + interval);
            while (candidate <= last + 2) candidate += 12;
            if (candidate > 76) break;
            out.push(new Note(candidate));
            last = candidate;
            index++;
        }
        return out;
    }

    // Strums the chord: strings struck `spread` beats apart, low to high
    // for a down stroke and high to low (and lighter) for an up stroke.
    strum(chord: Chord, direction: Strum = Strum.down, length: f64 = Dur.half,
          velocity: f64 = Velocity.mf, spread: f64 = 0.025): void {
        this.score.sync();
        let strings = this.voicing(chord);
        let count = strings.length;
        let up = direction == Strum.up;
        for (let i = 0; i < count; i++) {
            let s = up ? count - 1 - i : i;
            let v = velocity * (up ? 0.8 : 1) * (1 - 0.04 * <f64>i);
            let e = new Fx();
            e.panOffset = (<f64>s / <f64>(count - 1) - 0.5) * 0.4;
            this.note(strings[s].midi, Math.max(0.05, length - spread * <f64>i), v, e, 0, spread * <f64>i);
        }
        this.score.cursor += length;
    }

    // A strumming pattern: D for down, U for up, . for a held step, x for a
    // muted scratch. strumPattern(chord("G"), "D.DU.UDU", Dur.eighth).
    strumPattern(chord: Chord, pattern: string, step: f64 = Dur.eighth, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        for (let i = 0; i < pattern.length; i++) {
            let c = pattern.charCodeAt(i);
            if (c == 0x44 || c == 0x64) {
                this.strum(chord, Strum.down, step, velocity);
            } else if (c == 0x55 || c == 0x75) {
                this.strum(chord, Strum.up, step, velocity * 0.85);
            } else if (c == 0x78 || c == 0x58) {
                let muted = new Fx();
                muted.articulation = Articulation.pizzicato;
                muted.brightness = -0.6;
                let strings = this.voicing(chord);
                for (let k = 0; k < strings.length; k++) {
                    this.note(strings[k].midi, step * 0.3, velocity * 0.5, muted, 0, 0.01 * <f64>k);
                }
                this.score.cursor += step;
            } else if (c == 0x20 || c == 0x7C) {
                // spaces and bar lines are only for reading
            } else {
                this.score.cursor += step;
            }
        }
    }

    // Fingerpicking: each digit picks a string of the voicing (0 is the bass
    // string), "." rests. pick(chord("C"), "0 3 2 3 1 3 2 3", Dur.eighth).
    pick(chord: Chord, pattern: string, step: f64 = Dur.eighth, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let strings = this.voicing(chord);
        for (let i = 0; i < pattern.length; i++) {
            let c = pattern.charCodeAt(i);
            if (c >= 0x30 && c <= 0x39) {
                let s = min<i32>(c - 0x30, strings.length - 1);
                let v = s == 0 ? velocity : velocity * 0.82;
                this.note(strings[s].midi, step * 4, v);
                this.score.cursor += step;
            } else if (c == 0x2E || c == 0x2D) {
                this.score.cursor += step;
            }
        }
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        let chord = context.chord();
        if (name == "Strum down") {
            this.strum(chord, Strum.down, Math.max(context.length, Dur.half), context.velocity);
        } else if (name == "Strum up") {
            this.strum(chord, Strum.up, Math.max(context.length, Dur.half), context.velocity);
        } else if (name == "Strum pattern") {
            this.strumPattern(chord, "D.DU.UDU", Dur.eighth, context.velocity);
        } else if (name == "Fingerpick") {
            this.pick(chord, "0 3 2 3 1 3 2 3", Dur.eighth, context.velocity);
        }
    }
}

export enum HarpPreset {
    concert,
    celtic,
    koto,
}

export class Harp extends Plucked {
    constructor() {
        super("Harp", "Plucked", 0.32, 5, 0.45, 3800);
        this.summary = "Concert harp: soft centre-plucked strings, glissandi along any scale.";
        this.set(P.gain, 1.15);
        this.addPreset("Concert Harp", "Soft and resonant", "");
        this.addPreset("Celtic", "Brighter wire strings", "Brightness=0.6; Pick position=0.3; Sustain=3.5; Body tone=6000");
        this.addPreset("Koto", "Plucked near the bridge", "Brightness=0.75; Pick position=0.08; Sustain=2.2; Body tone=7000");
        this.actions.push("Glissando");
        this.actions.push("Rolled chord");
    }

    preset(preset: HarpPreset): void {
        this.applyPreset(<i32>preset);
    }

    // Sweeps the strings of a scale between two degrees in `length` beats.
    glissando(scale: Scale, fromDegree: i32, toDegree: i32, length: f64 = Dur.half,
              octave: i32 = 3, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let notes = scale.run(fromDegree, toDegree, octave);
        let each = length / <f64>notes.length;
        for (let i = 0; i < notes.length; i++) {
            let swell = 0.7 + 0.3 * <f64>i / <f64>notes.length;
            this.note(notes[i].midi, Dur.whole, velocity * swell, null, 0, each * <f64>i);
        }
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Glissando") {
            let size = context.scale().size;
            this.glissando(context.scale(), 1, size * 2 + 1, Dur.whole, context.octave - 1, context.velocity);
        }
    }
}

export enum FingerBassPreset {
    fingered,
    picked,
    muted,
    upright,
}

// Fingered electric bass on a plucked string: roots, lines and walking.
export class FingerBass extends Plucked {
    constructor() {
        super("Finger Bass", "Bass", 0.28, 2.5, 0.12, 1600);
        this.summary = "Round electric bass: roots, scale-degree lines, walking bass through chord changes.";
        this.set(P.gain, 1.1);
        this.addPreset("Fingered", "Round electric bass", "");
        this.addPreset("Picked", "Brighter attack", "Brightness=0.6; Pick position=0.08; Body tone=3200");
        this.addPreset("Muted", "Thumpy, palm muted", "Palm mute=0.6; Brightness=0.15; Body tone=1100");
        this.addPreset("Upright", "Woody double bass", "Brightness=0.2; Sustain=1.6; Pick position=0.2; Body tone=900");
        this.actions = new Array<string>();
        this.actions.push("Note");
        this.actions.push("Degree");
        this.actions.push("Root groove");
        this.actions.push("Degree line");
        this.actions.push("Walking");
    }

    preset(preset: FingerBassPreset): void {
        this.applyPreset(<i32>preset);
    }

    // The chord's root (or slash bass) in the bass register.
    root(chord: Chord, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf, octave: i32 = 2): void {
        let bass = chord.bass;
        let pc = bass != null ? bass.pitchClass : chord.root.pitchClass;
        this.play(Note.of(pc, octave), length, velocity);
    }

    // Roots and octaves on a step pattern: x root, o octave up, . rest.
    groove(chord: Chord, pattern: string, step: f64 = Dur.eighth, velocity: f64 = Velocity.mf, octave: i32 = 2): void {
        this.score.sync();
        let root = Note.of(chord.root.pitchClass, octave);
        for (let i = 0; i < pattern.length; i++) {
            let c = pattern.charCodeAt(i);
            if (c == 0x78 || c == 0x58) {
                this.note(root.midi, step * 0.9, velocity * (c == 0x58 ? 1 : 0.85));
                this.score.cursor += step;
            } else if (c == 0x6F) {
                this.note(root.midi + 12, step * 0.9, velocity * 0.8);
                this.score.cursor += step;
            } else if (c == 0x2E || c == 0x2D) {
                this.score.cursor += step;
            }
        }
    }

    // A line of scale degrees: "1 . 5 8 7 . 5 3", "." rests, `step` each.
    line(scale: Scale, degrees: string, step: f64 = Dur.eighth, octave: i32 = 2, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let parts = degrees.split(" ");
        for (let i = 0; i < parts.length; i++) {
            let part = parts[i];
            if (part.length == 0) continue;
            if (part == "." || part == "-") {
                this.score.cursor += step;
                continue;
            }
            let d = I32.parseInt(part);
            this.note(scale.degree(d, octave).midi, step * 0.92, velocity);
            this.score.cursor += step;
        }
    }

    // A walking bass through the chords: four quarter notes per chord,
    // root, chord tone, chord tone, then a chromatic approach to the next
    // root.
    walk(chords: Array<Chord>, beatsPerChord: f64 = Dur.whole, velocity: f64 = Velocity.mf, octave: i32 = 2): void {
        this.score.sync();
        let steps = <i32>Math.max(1, Math.round(beatsPerChord));
        for (let c = 0; c < chords.length; c++) {
            let chord = chords[c];
            let next = chords[(c + 1) % chords.length];
            let root = Note.of(chord.root.pitchClass, octave);
            let target = Note.of(next.root.pitchClass, octave);
            let third = root.midi + <f64>chord.intervals[min<i32>(1, chord.intervals.length - 1)];
            let fifth = root.midi + <f64>chord.intervals[min<i32>(2, chord.intervals.length - 1)];
            for (let s = 0; s < steps; s++) {
                let midi: f64;
                if (s == 0) midi = root.midi;
                else if (s == steps - 1) midi = target.midi + (target.midi > root.midi ? -1 : 1);
                else if (s % 2 == 1) midi = third;
                else midi = fifth;
                this.note(midi, Dur.quarter * 0.9, velocity * (s == 0 ? 1 : 0.85));
                this.score.cursor += Dur.quarter;
            }
        }
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        let octave = min<i32>(context.octave, 3) - 1;
        if (name == "Note") {
            this.play(Note.of(context.root, octave), context.length, context.velocity);
        } else if (name == "Degree") {
            this.play(context.scale().degree(context.degree, octave), context.length, context.velocity);
        } else if (name == "Root groove") {
            this.groove(context.chord(), "x..xo.x.x..xo.x.", Dur.sixteenth, context.velocity, octave);
        } else if (name == "Degree line") {
            this.line(context.scale(), "1 . 1 5 8 . 7 5", Dur.eighth, octave, context.velocity);
        } else if (name == "Walking") {
            this.walk(progression("ii7 V7 I vi7", context.scale(), octave + 2), Dur.whole, context.velocity, octave);
        }
    }
}

export enum StringsPreset {
    ensemble,
    chamber,
    cinematic,
    staccato,
    darkCellos,
}

// A bowed string section: detuned saws, ensemble width, slow bow attack,
// vibrato; arco, pizzicato, tremolo and swells.
export class Strings extends Melodic {
    cAttack: Control;
    cRelease: Control;
    cBrightness: Control;
    cEnsemble: Control;
    cVibrato: Control;

    constructor() {
        super("Strings", "Bowed", Model.sub);
        this.summary = "String section: arco, pizzicato, measured tremolo and swells.";
        this.set(P.gain, 0.55);
        this.set(P.velocity, 0.6);
        this.set(P.decay, 1.5);
        this.set(P.sustain, 0.85);
        this.set(P.vibratoRate, 5.3);
        this.set(SubP.wave1, <f64>Wave.saw);
        this.set(SubP.wave2, <f64>Wave.saw);
        this.set(SubP.detune2, 9);
        this.set(SubP.mix2, 0.45);
        this.set(SubP.resonance, 0.08);
        this.set(SubP.envAmount, 0.5);
        this.set(SubP.keyTrack, 0.6);
        this.set(SubP.fAttack, 0.3);
        this.set(SubP.fDecay, 1);
        this.set(SubP.fSustain, 0.6);
        this.set(SubP.fRelease, 0.6);
        this.set(SubP.velToCutoff, 0.8);
        this.cAttack = this.control("Bow attack", P.attack, 0.005, 2, 0.22, "s");
        this.cRelease = this.control("Release", P.release, 0.05, 3, 0.6, "s");
        this.cBrightness = this.control("Brightness", SubP.cutoff, 300, 8000, 2600, "Hz");
        this.cEnsemble = this.control("Ensemble", SubP.unison, 0, 30, 12, "ct");
        this.cVibrato = this.control("Vibrato", P.vibratoDepth, 0, 0.5, 0.12, "st");
        this.addPreset("Ensemble", "Full section", "");
        this.addPreset("Chamber", "Few players, close", "Ensemble=4; Bow attack=0.1; Brightness=3600; Vibrato=0.16");
        this.addPreset("Cinematic", "Slow, wide, lush", "Bow attack=0.9; Release=2.6; Ensemble=20; mix.reverb=0.5");
        this.addPreset("Staccato", "Short bow strokes", "Bow attack=0.01; Release=0.08; Vibrato=0");
        this.addPreset("Dark Cellos", "Low and warm", "Brightness=900; Bow attack=0.3; Vibrato=0.08");
        this.actions = melodicActions();
        this.actions.push("Pizzicato");
        this.actions.push("Tremolo");
        this.actions.push("Swell");
    }

    preset(preset: StringsPreset): void {
        this.applyPreset(<i32>preset);
    }

    // A plucked note.
    pizzicato(note: Note, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf): void {
        let e = new Fx();
        e.articulation = Articulation.pizzicato;
        this.play(note, length, velocity, e);
    }

    // Measured tremolo: the chord bowed `rate` times per beat.
    tremolo(chord: Chord, length: f64 = Dur.whole, rate: f64 = 8, velocity: f64 = Velocity.mp): void {
        this.score.sync();
        let strokes = <i32>Math.max(1, Math.round(length * rate));
        let step = length / <f64>strokes;
        let notes = chord.notes();
        for (let s = 0; s < strokes; s++) {
            for (let k = 0; k < notes.length; k++) {
                this.note(notes[k].midi, step * 0.9, velocity * (s % 2 == 0 ? 1 : 0.85), null, 0, step * <f64>s);
            }
        }
        this.score.cursor += length;
    }

    // A chord that grows from nothing over most of its length.
    swell(chord: Chord, length: f64 = Dur.whole, velocity: f64 = Velocity.f): void {
        let e = new Fx();
        e.articulation = Articulation.swell;
        this.together(chord.notes(), length, velocity, e);
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Pizzicato") {
            let notes = context.chord().notes();
            for (let i = 0; i < notes.length; i++) this.pizzicato(notes[i], Dur.eighth, context.velocity);
        } else if (name == "Tremolo") {
            this.tremolo(context.chord(), Dur.whole, 8, context.velocity);
        } else if (name == "Swell") {
            this.swell(context.chord(), Dur.whole * 1.5, context.velocity);
        }
    }
}
