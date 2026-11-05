// Synthesizers and winds on the subtractive model: bass, lead, pad, brass
// and flute.

import { Control, Melodic, PlayContext, melodicActions } from "./instrument";
import { Model, P, SubP, Wave } from "../engine/protocol";
import { Note } from "../music/pitch";
import { Chord } from "../music/chord";
import { Scale } from "../music/scale";
import { Dur, Velocity } from "../music/time";
import { Fx } from "../studio/score";

const WAVES: Array<string> = ["sine", "triangle", "saw", "square"];

// The common filter and envelope controls of a subtractive patch.
export abstract class Synth extends Melodic {
    cCutoff: Control;
    cResonance: Control;

    constructor(name: string, family: string, cutoff: f64, resonance: f64) {
        super(name, family, Model.sub);
        this.set(P.velocity, 0.6);
        this.cCutoff = this.control("Cutoff", SubP.cutoff, 60, 12000, cutoff, "Hz");
        this.cResonance = this.control("Resonance", SubP.resonance, 0, 0.95, resonance);
    }

    get cutoff(): f64 { return this.cCutoff.value; }
    set cutoff(value: f64) { this.setControl(this.cCutoff, value); }

    get resonance(): f64 { return this.cResonance.value; }
    set resonance(value: f64) { this.setControl(this.cResonance, value); }

    // Moves the filter over `length` beats from `from` Hz to `to` Hz in
    // `steps` jumps (automation), without moving the cursor.
    sweep(from: f64, to: f64, length: f64, steps: i32 = 16): void {
        for (let i = 0; i <= steps; i++) {
            let t = <f64>i / <f64>steps;
            let hz = from * Math.pow(to / from, t);
            this.automate(SubP.cutoff, hz, length * t);
        }
        this.cCutoff.value = to;
    }

    // Two notes alternating quickly for `length` beats.
    trill(note: Note, interval: f64 = 2, length: f64 = Dur.half, rate: f64 = 8, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let strokes = <i32>Math.max(2, Math.round(length * rate));
        let step = length / <f64>strokes;
        for (let i = 0; i < strokes; i++) {
            let midi = i % 2 == 0 ? note.midi : note.midi + interval;
            this.note(midi, step * 0.95, velocity, null, 0, step * <f64>i);
        }
        this.score.cursor += length;
    }
}

export enum SynthBassPreset {
    analog,
    acid,
    sub,
    square,
    pluck,
}

// A monophonic analog-style bass: saw and sub, a squelchy filter envelope,
// glide between overlapping notes.
export class SynthBass extends Synth {
    cEnvelope: Control;
    cDecay: Control;
    cGlide: Control;
    cWave: Control;

    constructor() {
        super("Synth Bass", "Bass", 380, 0.5);
        this.summary = "Mono analog bass: filter envelope, glide, and degree-based lines over a scale.";
        this.set(P.gain, 0.5);
        this.set(P.attack, 0.002);
        this.set(P.sustain, 0.7);
        this.set(P.release, 0.06);
        this.set(P.mono, 1);
        this.set(SubP.wave2, <f64>Wave.square);
        this.set(SubP.mix2, 0.3);
        this.set(SubP.semi2, -12);
        this.set(SubP.sub, 0.45);
        this.set(SubP.keyTrack, 0.4);
        this.set(SubP.fAttack, 0.001);
        this.set(SubP.fSustain, 0.05);
        this.set(SubP.fRelease, 0.1);
        this.set(SubP.velToCutoff, 0.6);
        this.cWave = this.choice("Wave", SubP.wave1, WAVES, Wave.saw);
        this.cEnvelope = this.control("Envelope", SubP.envAmount, 0, 6, 2.6, "oct");
        this.cDecay = this.control("Decay", SubP.fDecay, 0.02, 1.5, 0.22, "s");
        this.set(P.decay, 0.5);
        this.cGlide = this.control("Glide", P.glide, 0, 0.3, 0.035, "s");
        this.addPreset("Analog", "Fat saw with a squelch", "");
        this.addPreset("Acid", "Resonant 303-style squelch", "Resonance=0.86; Envelope=4.2; Decay=0.16; Cutoff=260; Glide=0.06");
        this.addPreset("Sub", "Pure low end", "Wave=0; Cutoff=180; Resonance=0; Envelope=0.3");
        this.addPreset("Square", "Hollow, punchy", "Wave=3; Cutoff=650; Resonance=0.25; Envelope=1.8");
        this.addPreset("Pluck", "Short and percussive", "Cutoff=300; Envelope=3.5; Decay=0.09; Resonance=0.4");
        this.actions = new Array<string>();
        this.actions.push("Note");
        this.actions.push("Degree");
        this.actions.push("Degree line");
        this.actions.push("Acid line");
        this.actions.push("Slide");
    }

    preset(preset: SynthBassPreset): void {
        this.applyPreset(<i32>preset);
    }

    // A line of scale degrees, one per step: "1 1 . 5 b7 8 ~ 5". A b or #
    // before a degree moves it a semitone, "." rests, "~" holds the previous
    // note on, and "^" before a degree slides into it (the notes overlap, so
    // the mono patch glides).
    line(scale: Scale, degrees: string, step: f64 = Dur.sixteenth, octave: i32 = 2,
         velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let parts = degrees.split(" ");
        let lastStart: f64 = -1;
        let lastMidi: f64 = 0;
        let held: f64 = 0;
        for (let i = 0; i <= parts.length; i++) {
            let part = i < parts.length ? parts[i] : ".";
            if (part.length == 0) continue;
            if (part == "~") {
                held += step;
                this.score.cursor += step;
                continue;
            }
            let slide = part.charAt(0) == "^";
            if (lastStart >= 0) {
                let gate = slide ? held + step * 0.25 : held - step * 0.12;
                this.note(lastMidi, gate, velocity, null, 0, lastStart - this.score.cursor);
                lastStart = -1;
            }
            if (i == parts.length) break;
            if (part == "." || part == "-") {
                this.score.cursor += step;
                continue;
            }
            let text = slide ? part.substring(1) : part;
            let shift = 0;
            while (text.length > 1 && (text.charAt(0) == "b" || text.charAt(0) == "#")) {
                shift += text.charAt(0) == "b" ? -1 : 1;
                text = text.substring(1);
            }
            let d = I32.parseInt(text);
            lastMidi = scale.degree(d, octave).midi + <f64>shift;
            lastStart = this.score.cursor;
            held = step;
            this.score.cursor += step;
        }
    }

    // A note that slides up into its pitch from `from`.
    slide(from: Note, to: Note, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf): void {
        let e = new Fx();
        e.glideFrom = from.midi;
        this.play(to, length, velocity, e);
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        let octave = min<i32>(context.octave, 3) - 1;
        if (name == "Note") {
            this.play(Note.of(context.root, octave), context.length, context.velocity);
        } else if (name == "Degree") {
            this.play(context.scale().degree(context.degree, octave), context.length, context.velocity);
        } else if (name == "Degree line") {
            this.line(context.scale(), "1 . 1 8 . 1 5 . 1 . b7 . 8 ~ 5 .", Dur.sixteenth, octave, context.velocity);
        } else if (name == "Acid line") {
            this.sweep(250, 3200, Dur.whole, 24);
            this.line(context.scale(), "1 8 ^1 ~ 3 1 ^8 5 1 ~ b7 ^8 1 3 ~ ^5", Dur.sixteenth, octave, context.velocity);
            this.sweep(3200, this.cCutoff.value < 3200 ? 380 : this.cCutoff.value, Dur.quarter, 4);
        } else if (name == "Slide") {
            this.slide(Note.of(context.root, octave).down(5), Note.of(context.root, octave), Dur.half, context.velocity);
        }
    }
}

export enum LeadPreset {
    squareLead,
    sawLead,
    whistle,
    screamer,
    chiptune,
}

// A monophonic lead: glide, vibrato and pitch bends per note.
export class Lead extends Synth {
    cWave: Control;
    cPulse: Control;
    cGlide: Control;
    cVibrato: Control;
    cDetune: Control;

    constructor() {
        super("Lead", "Synth", 2600, 0.3);
        this.summary = "Mono lead: glide, vibrato, bends, slides and trills; expressive per-note Fx.";
        this.set(P.gain, 0.36);
        this.set(P.attack, 0.006);
        this.set(P.decay, 0.4);
        this.set(P.sustain, 0.8);
        this.set(P.release, 0.18);
        this.set(P.mono, 1);
        this.set(P.vibratoRate, 5.6);
        this.set(SubP.wave2, <f64>Wave.saw);
        this.set(SubP.mix2, 0.5);
        this.set(SubP.envAmount, 1.4);
        this.set(SubP.keyTrack, 0.5);
        this.set(SubP.fAttack, 0.01);
        this.set(SubP.fDecay, 0.35);
        this.set(SubP.fSustain, 0.4);
        this.set(SubP.fRelease, 0.2);
        this.cWave = this.choice("Wave", SubP.wave1, WAVES, Wave.square);
        this.cPulse = this.control("Pulse width", SubP.pulseWidth, 0.1, 0.9, 0.4);
        this.cDetune = this.control("Detune", SubP.detune2, 0, 30, 7, "ct");
        this.cGlide = this.control("Glide", P.glide, 0, 0.4, 0.05, "s");
        this.cVibrato = this.control("Vibrato", P.vibratoDepth, 0, 1, 0.1, "st");
        this.addPreset("Square Lead", "Hollow, singing", "");
        this.addPreset("Saw Lead", "Bright detuned saws", "Wave=2; Detune=12; Cutoff=3800");
        this.addPreset("Whistle", "Pure sine, slow glide", "Wave=0; Glide=0.12; Vibrato=0.25; Cutoff=6000; Resonance=0");
        this.addPreset("Screamer", "Resonant and edgy", "Wave=2; Cutoff=4200; Resonance=0.72; mix.drive=0.4");
        this.addPreset("Chiptune", "Thin 8-bit pulse", "Wave=3; Pulse width=0.13; Detune=0; Glide=0; Vibrato=0; Cutoff=12000; Resonance=0");
        this.actions = melodicActions();
        this.actions.push("Bend up");
        this.actions.push("Slide in");
        this.actions.push("Trill");
        this.actions.push("Riff");
    }

    preset(preset: LeadPreset): void {
        this.applyPreset(<i32>preset);
    }

    // A note bent up (or down) by `semitones` over its first half.
    bendNote(note: Note, semitones: f64, length: f64 = Dur.half, velocity: f64 = Velocity.mf): void {
        this.play(note, length, velocity, new Fx().bend(semitones, length * 0.5).vibrato(0.25));
    }

    slide(from: Note, to: Note, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf): void {
        this.play(to, length, velocity, new Fx().slideFrom(from));
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        let note = context.note().octaveUp();
        if (name == "Bend up") {
            this.bendNote(note.down(2), 2, Dur.whole, context.velocity);
        } else if (name == "Slide in") {
            this.slide(note.down(7), note, Dur.half, context.velocity);
        } else if (name == "Trill") {
            this.trill(note, 2, Dur.whole, 10, context.velocity);
        } else if (name == "Riff") {
            let s = context.scale();
            let o = context.octave + 1;
            this.degree(s, 5, o, Dur.eighth, context.velocity);
            this.degree(s, 6, o, Dur.eighth, context.velocity);
            this.degree(s, 8, o, Dur.dotted(Dur.eighth), context.velocity);
            this.degree(s, 6, o, Dur.sixteenth, context.velocity);
            this.play(s.degree(5, o), Dur.half, context.velocity, new Fx().vibrato(0.3));
        }
    }
}

export enum PadPreset {
    warm,
    glass,
    darkDrone,
    sweep,
    airy,
}

// A wide, slow pad: detuned saws, a slowly opening filter.
export class Pad extends Synth {
    cAttack: Control;
    cRelease: Control;
    cMotion: Control;
    cWidth: Control;

    constructor() {
        super("Pad", "Synth", 1300, 0.22);
        this.summary = "Warm unison pad: slow attack, evolving filter, long release; holds chords.";
        this.set(P.gain, 0.42);
        this.set(P.velocity, 0.3);
        this.set(P.decay, 2);
        this.set(P.sustain, 0.9);
        this.set(SubP.wave1, <f64>Wave.saw);
        this.set(SubP.wave2, <f64>Wave.saw);
        this.set(SubP.detune2, 11);
        this.set(SubP.mix2, 0.5);
        this.set(SubP.keyTrack, 0.4);
        this.set(SubP.fAttack, 2.2);
        this.set(SubP.fDecay, 3);
        this.set(SubP.fSustain, 0.45);
        this.set(SubP.fRelease, 2);
        this.cAttack = this.control("Attack", P.attack, 0.01, 4, 1.1, "s");
        this.cRelease = this.control("Release", P.release, 0.1, 6, 2.4, "s");
        this.cMotion = this.control("Motion", SubP.envAmount, 0, 4, 1.4, "oct");
        this.cWidth = this.control("Width", SubP.unison, 0, 40, 18, "ct");
        this.addPreset("Warm", "Soft analog strings", "");
        this.addPreset("Glass", "Bright and shimmering", "Cutoff=4200; Motion=0.5; Width=26; mix.chorus=0.5");
        this.addPreset("Dark Drone", "Slow, low, brooding", "Cutoff=480; Attack=3; Release=5.5; Resonance=0.35");
        this.addPreset("Sweep", "Resonant filter swell", "Cutoff=400; Motion=3.6; Resonance=0.6; Attack=1.5");
        this.addPreset("Airy", "Thin and wide", "Cutoff=6500; Resonance=0; Width=38; Attack=2; mix.reverb=0.55");
        this.actions = melodicActions();
        this.actions.push("Hold chord");
        this.actions.push("Sweep");
    }

    preset(preset: PadPreset): void {
        this.applyPreset(<i32>preset);
    }

    // A chord held for `bars` bars of 4/4.
    hold(chord: Chord, bars: f64 = 1, velocity: f64 = Velocity.mp): void {
        this.chord(chord, Dur.bars(bars), velocity);
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Hold chord") {
            this.hold(context.chord(), 2, context.velocity);
        } else if (name == "Sweep") {
            let base = this.cCutoff.value;
            this.sweep(250, 5000, Dur.whole * 2, 32);
            this.chord(context.chord(), Dur.whole * 2, context.velocity);
            this.sweep(5000, base, Dur.whole, 8);
        }
    }
}

export enum BrassPreset {
    section,
    softHorns,
    stabs,
    eighties,
}

// Brass section: the filter opens with the breath (a bright attack), then
// settles; stabs, swells and falls.
export class Brass extends Synth {
    cAttack: Control;
    cBite: Control;

    constructor() {
        super("Brass", "Winds", 850, 0.12);
        this.summary = "Synth brass section: punchy stabs, slow swells and falls off the note.";
        this.set(P.gain, 0.34);
        this.set(P.decay, 0.6);
        this.set(P.sustain, 0.85);
        this.set(P.release, 0.18);
        this.set(P.vibratoRate, 5);
        this.set(P.vibratoDepth, 0.06);
        this.set(SubP.wave1, <f64>Wave.saw);
        this.set(SubP.wave2, <f64>Wave.saw);
        this.set(SubP.detune2, 6);
        this.set(SubP.mix2, 0.5);
        this.set(SubP.keyTrack, 0.7);
        this.set(SubP.fAttack, 0.07);
        this.set(SubP.fDecay, 0.45);
        this.set(SubP.fSustain, 0.45);
        this.set(SubP.fRelease, 0.2);
        this.set(SubP.velToCutoff, 1);
        this.cAttack = this.control("Attack", P.attack, 0.005, 1, 0.035, "s");
        this.cBite = this.control("Bite", SubP.envAmount, 0, 4, 2, "oct");
        this.addPreset("Section", "Bright brass section", "");
        this.addPreset("Soft Horns", "French horns, mellow", "Attack=0.12; Bite=1; Cutoff=550");
        this.addPreset("Stabs", "Punchy and short", "Attack=0.004; Bite=3.3; Cutoff=1000");
        this.addPreset("80s Synth Brass", "Resonant and wide", "Cutoff=1400; Resonance=0.32; Bite=2.6; mix.chorus=0.4");
        this.actions = melodicActions();
        this.actions.push("Stab");
        this.actions.push("Swell");
        this.actions.push("Fall");
    }

    preset(preset: BrassPreset): void {
        this.applyPreset(<i32>preset);
    }

    stab(chord: Chord, length: f64 = Dur.eighth, velocity: f64 = Velocity.f): void {
        this.together(chord.notes(), length * 0.7, velocity, new Fx().bright(0.3));
        this.score.cursor += length * 0.3;
    }

    swell(note: Note, length: f64 = Dur.whole, velocity: f64 = Velocity.f): void {
        let e = new Fx();
        e.articulation = 2;
        this.play(note, length, velocity, e);
    }

    // The note, then a drop of `semitones` in its last quarter.
    fall(note: Note, length: f64 = Dur.half, semitones: f64 = 5, velocity: f64 = Velocity.f): void {
        this.score.sync();
        this.note(note.midi, length * 0.7, velocity);
        this.note(note.midi, length * 0.3, velocity * 0.7, new Fx().bend(-semitones, length * 0.3), 0, length * 0.7);
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Stab") {
            this.stab(context.chord(), Dur.quarter, context.velocity);
            this.stab(context.chord(), Dur.quarter, context.velocity);
        } else if (name == "Swell") {
            this.swell(context.note(), Dur.whole, context.velocity);
        } else if (name == "Fall") {
            this.fall(context.note().octaveUp(), Dur.whole, 5, context.velocity);
        }
    }
}

export enum FlutePreset {
    concert,
    breathy,
    panFlute,
    piccolo,
}

// Flute: a soft sine and triangle tone with breath noise riding the
// envelope, and a delayed vibrato.
export class Flute extends Synth {
    cBreath: Control;
    cVibrato: Control;
    cAttack: Control;

    constructor() {
        super("Flute", "Winds", 3200, 0.05);
        this.summary = "Breathy flute: delayed vibrato, breath noise, trills and grace notes.";
        this.set(P.gain, 0.7);
        this.set(P.decay, 0.5);
        this.set(P.sustain, 0.9);
        this.set(P.release, 0.12);
        this.set(P.vibratoRate, 5.1);
        this.set(SubP.wave1, <f64>Wave.sine);
        this.set(SubP.wave2, <f64>Wave.triangle);
        this.set(SubP.mix2, 0.25);
        this.set(SubP.semi2, 12);
        this.set(SubP.keyTrack, 1);
        this.set(SubP.envAmount, 0.4);
        this.set(SubP.fAttack, 0.08);
        this.set(SubP.fDecay, 0.3);
        this.set(SubP.fSustain, 0.6);
        this.cBreath = this.control("Breath", SubP.breath, 0, 0.6, 0.14);
        this.cVibrato = this.control("Vibrato", P.vibratoDepth, 0, 0.6, 0.16, "st");
        this.cAttack = this.control("Attack", P.attack, 0.005, 0.5, 0.06, "s");
        this.addPreset("Concert", "Clean silver flute", "");
        this.addPreset("Breathy", "Lots of air", "Breath=0.42; Cutoff=2400");
        this.addPreset("Pan Flute", "Chiffy, no vibrato", "Breath=0.3; Vibrato=0; Attack=0.1; mix.reverb=0.4");
        this.addPreset("Piccolo", "Bright and piercing", "Cutoff=7000; Breath=0.08; Vibrato=0.1; Attack=0.03");
        this.actions = melodicActions();
        this.actions.push("Trill");
        this.actions.push("Grace note");
    }

    preset(preset: FlutePreset): void {
        this.applyPreset(<i32>preset);
    }

    // A quick grace note a step above, then the note.
    grace(note: Note, length: f64 = Dur.half, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        this.note(note.midi + 2, Dur.thirtySecond, velocity * 0.8);
        this.note(note.midi, length - Dur.thirtySecond, velocity, null, 0, Dur.thirtySecond);
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        let note = context.note().octaveUp();
        if (name == "Trill") {
            this.trill(note, 2, Dur.whole, 9, context.velocity);
        } else if (name == "Grace note") {
            this.grace(note, Dur.half, context.velocity);
        }
    }
}
