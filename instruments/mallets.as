// Mallet and bell instruments, all on the modal model: struck bars and
// bells as banks of decaying partials.

import { Control, Melodic, PlayContext, melodicActions } from "./instrument";
import { Body, FmP, ModalP, Model, P } from "../engine/protocol";
import { Note } from "../music/pitch";
import { Chord } from "../music/chord";
import { Scale } from "../music/scale";
import { Dur, Velocity } from "../music/time";
import { Arp, arpeggiate } from "../music/phrase";
import { Fx } from "../studio/score";

// The shared setup of a modal mallet instrument.
export abstract class Mallet extends Melodic {
    cHardness: Control;
    cDecay: Control;
    cDamping: Control;

    constructor(name: string, family: string, body: i32, decay: f64, hardness: f64) {
        super(name, family, Model.modal);
        this.set(ModalP.body, <f64>body);
        this.set(P.gain, 0.9);
        this.set(P.velocity, 0.75);
        this.set(P.release, 0.25);
        this.set(ModalP.pedal, 1);
        this.cHardness = this.control("Mallet", ModalP.hardness, 0, 1, hardness);
        this.cDecay = this.control("Decay", ModalP.decayTime, 0.2, 12, decay, "s");
        this.cDamping = this.control("Damping", ModalP.damping, 0, 3, 0.6);
        this.actions = melodicActions();
        this.actions.push("Tremolo roll");
    }

    // Mallet hardness, 0 (yarn) .. 1 (brass).
    get mallet(): f64 { return this.cHardness.value; }
    set mallet(value: f64) { this.setControl(this.cHardness, value); }

    // A sustained roll: the note struck `rate` times per beat, alternating
    // mallets, for `length` beats.
    tremolo(note: Note, length: f64 = Dur.whole, rate: f64 = 8, velocity: f64 = Velocity.mp): void {
        this.score.sync();
        let strokes = <i32>Math.max(1, Math.round(length * rate));
        let step = length / <f64>strokes;
        for (let i = 0; i < strokes; i++) {
            let swell = 0.75 + 0.25 * Math.sin(Math.PI * <f64>i / <f64>strokes);
            let hand = i % 2 == 0 ? 1.0 : 0.88;
            this.note(note.midi, step * 2, velocity * swell * hand, null, 0, step * <f64>i);
        }
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Tremolo roll") {
            this.tremolo(context.note(), Math.max(context.length, Dur.half), 8, context.velocity);
        } else {
            this.performMallet(name, context);
        }
    }

    performMallet(name: string, context: PlayContext): void {}
}

export enum MarimbaPreset {
    concert,
    yarn,
    hard,
    xylophone,
}

export class Marimba extends Mallet {
    constructor() {
        super("Marimba", "Mallets", Body.marimba, 1.6, 0.5);
        this.summary = "Rosewood bars tuned 1:4:10 with resonator warmth; rolls sustain notes.";
        this.addPreset("Concert", "Medium mallets", "");
        this.addPreset("Yarn", "Soft, round, woody", "Mallet=0.15; Decay=2; Damping=0.4");
        this.addPreset("Hard Mallets", "Clacky and present", "Mallet=0.9; Decay=1.3");
        this.addPreset("Xylophone", "Dry, bright, short", "Mallet=1; Decay=0.45; Damping=2.2; mix.reverb=0.25");
    }

    preset(preset: MarimbaPreset): void {
        this.applyPreset(<i32>preset);
    }
}

export enum VibraphonePreset {
    classic,
    noMotor,
    fastMotor,
    dampened,
    coolJazz,
}

// Vibraphone: long-ringing aluminium bars, a damper pedal and a motor that
// spins the resonator discs for its pulsing vibrato.
export class Vibraphone extends Mallet {
    cMotor: Control;
    cMotorDepth: Control;
    cPedal: Control;

    constructor() {
        super("Vibraphone", "Mallets", Body.vibraphone, 5, 0.35);
        this.summary = "Aluminium bars with a damper pedal and a motor tremolo you can speed up or stop.";
        this.cMotor = this.control("Motor speed", ModalP.tremoloRate, 0, 10, 5.2, "Hz");
        this.cMotorDepth = this.control("Motor depth", ModalP.tremoloDepth, 0, 1, 0.4);
        this.cPedal = this.choice("Pedal", ModalP.pedal, ["up", "down"], 1);
        this.addPreset("Classic", "Slow motor, pedal down", "");
        this.addPreset("No Motor", "Pure ringing bars", "Motor speed=0; Motor depth=0");
        this.addPreset("Fast Motor", "Shimmering vibrato", "Motor speed=8.5; Motor depth=0.55");
        this.addPreset("Dampened", "Pedal up, short and dry", "Pedal=0; Decay=2.5; Mallet=0.5");
        this.addPreset("Cool Jazz", "Soft mallets, wide room", "Mallet=0.2; Motor speed=4; Motor depth=0.3; mix.reverb=0.4");
        this.actions.push("Motor off");
        this.actions.push("Motor on");
    }

    preset(preset: VibraphonePreset): void {
        this.applyPreset(<i32>preset);
    }

    // Spins the motor at `speed` Hz, or stops it.
    motor(on: bool, speed: f64 = 5.2): void {
        this.cMotor.value = on ? speed : 0;
        this.automate(ModalP.tremoloRate, on ? speed : 0);
        this.automate(ModalP.tremoloDepth, on ? this.cMotorDepth.value : 0);
    }

    pedal(down: bool): void {
        this.cPedal.value = down ? 1 : 0;
        this.automate(ModalP.pedal, down ? 1 : 0);
    }

    override performMallet(name: string, context: PlayContext): void {
        if (name == "Motor off") this.motor(false);
        else if (name == "Motor on") this.motor(true);
    }
}

export enum GlockenspielPreset {
    orchestral,
    musicBox,
    toy,
}

export class Glockenspiel extends Mallet {
    constructor() {
        super("Glockenspiel", "Mallets", Body.glockenspiel, 3, 0.8);
        this.summary = "Steel bars, bright and high; at home from octave 5 up.";
        this.addPreset("Orchestral", "Brass mallets, long ring", "");
        this.addPreset("Music Box", "Small, soft, close", "Mallet=0.5; Decay=1.4; Damping=1.2; mix.reverb=0.2");
        this.addPreset("Toy", "Short and plinky", "Mallet=1; Decay=0.6; Damping=2.5");
        this.actions.push("Sparkle");
    }

    preset(preset: GlockenspielPreset): void {
        this.applyPreset(<i32>preset);
    }

    // A quick shimmer up a scale and back.
    sparkle(scale: Scale, octave: i32 = 5, step: f64 = Dur.thirtySecond, velocity: f64 = Velocity.mp): void {
        this.score.sync();
        let up = scale.run(1, scale.size + 1, octave);
        for (let i = 0; i < up.length; i++) {
            this.note(up[i].midi, step * 4, velocity * (0.7 + 0.3 * <f64>i / <f64>up.length));
            this.score.cursor += step;
        }
    }

    override performMallet(name: string, context: PlayContext): void {
        if (name == "Sparkle") this.sparkle(context.scale(), context.octave + 1);
    }
}

export enum TubularBellsPreset {
    orchestral,
    churchBell,
    handBell,
}

// Tubular bells: inharmonic bell partials with a long, beating decay.
export class TubularBells extends Mallet {
    constructor() {
        super("Tubular Bells", "Mallets", Body.bell, 7, 0.6);
        this.summary = "Orchestral chimes: inharmonic partials (hum, tierce, quint, nominal) ringing for seconds.";
        this.set(P.gain, 0.8);
        this.addPreset("Orchestral", "Chimes, a few seconds", "");
        this.addPreset("Church Bell", "Huge, long, distant", "Decay=12; Mallet=0.75; Damping=0.2; mix.reverb=0.55");
        this.addPreset("Hand Bell", "Small and clear", "Decay=3; Mallet=0.9; Damping=1.2");
        this.actions.push("Toll");
        this.actions.push("Peal");
    }

    preset(preset: TubularBellsPreset): void {
        this.applyPreset(<i32>preset);
    }

    // One bell struck `times` times, `every` beats apart.
    toll(note: Note, times: i32 = 3, every: f64 = Dur.whole, velocity: f64 = Velocity.f): void {
        this.score.sync();
        for (let i = 0; i < times; i++) {
            this.note(note.midi, every, velocity * (1 - 0.08 * <f64>i));
            this.score.cursor += every;
        }
    }

    // Change ringing: the scale's top `bells` notes rung down in rounds,
    // swapping a pair each round.
    peal(scale: Scale, bells: i32 = 6, rounds: i32 = 3, step: f64 = Dur.quarter, octave: i32 = 4,
         velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let order = new Array<Note>();
        for (let i = bells; i >= 1; i--) order.push(scale.degree(i, octave));
        for (let r = 0; r < rounds; r++) {
            for (let i = 0; i < order.length; i++) {
                this.note(order[i].midi, step * 4, velocity);
                this.score.cursor += step;
            }
            let a = (r * 2) % (order.length - 1);
            let swap = order[a];
            order[a] = order[a + 1];
            order[a + 1] = swap;
        }
    }

    override performMallet(name: string, context: PlayContext): void {
        if (name == "Toll") this.toll(context.note(), 3, Dur.half, context.velocity);
        else if (name == "Peal") this.peal(context.scale(), 6, 2, Dur.eighth, context.octave, context.velocity);
    }
}

export enum KalimbaPreset {
    kalimba,
    mbira,
    softThumbs,
}

// Kalimba: thumb piano tines, short and woody.
export class Kalimba extends Mallet {
    constructor() {
        super("Kalimba", "Mallets", Body.kalimba, 2.2, 0.5);
        this.summary = "Thumb piano tines; thumbs() alternates the chord's notes left and right.";
        this.addPreset("Kalimba", "Warm tines", "");
        this.addPreset("Mbira", "Bright and buzzy", "Mallet=0.85; Decay=2.8; mix.drive=0.15");
        this.addPreset("Soft Thumbs", "Muted, gentle", "Mallet=0.15; Decay=1.4; Damping=1.2");
        this.actions.push("Thumbs");
    }

    preset(preset: KalimbaPreset): void {
        this.applyPreset(<i32>preset);
    }

    // The chord's notes picked alternately by the two thumbs, panned apart.
    thumbs(chord: Chord, step: f64 = Dur.eighth, cycles: i32 = 2, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let notes = arpeggiate(chord.notes(), Arp.outsideIn);
        for (let c = 0; c < cycles; c++) {
            for (let i = 0; i < notes.length; i++) {
                let e = new Fx();
                e.panOffset = i % 2 == 0 ? -0.35 : 0.35;
                this.note(notes[i].midi, step * 3, velocity, e);
                this.score.cursor += step;
            }
        }
    }

    override performMallet(name: string, context: PlayContext): void {
        if (name == "Thumbs") this.thumbs(context.chord(), Dur.eighth, 2, context.velocity);
    }
}

export enum SteelPanPreset {
    tenor,
    mellow,
    bright,
}

export class SteelPan extends Mallet {
    constructor() {
        super("Steel Pan", "Mallets", Body.steelPan, 1.5, 0.55);
        this.summary = "Caribbean steel drum: harmonic partials, bright attack, rolls for long notes.";
        this.addPreset("Tenor Pan", "Classic lead pan", "");
        this.addPreset("Mellow", "Rubber sticks, round", "Mallet=0.2; Decay=1.9");
        this.addPreset("Bright", "Ringing and sharp", "Mallet=0.9; Decay=1.2; Damping=0.3");
    }

    preset(preset: SteelPanPreset): void {
        this.applyPreset(<i32>preset);
    }
}


export enum CrystalBellPreset {
    glass,
    fmBell,
    tines,
    gong,
}

// FM bell: crystalline, inharmonic, long.
export class CrystalBell extends Melodic {
    cIndex: Control;
    cRatio: Control;
    cDecay: Control;

    constructor() {
        super("Crystal Bell", "Mallets", Model.fm);
        this.summary = "FM bell: an inharmonic modulator ratio makes metallic, glassy partials.";
        this.set(P.gain, 0.45);
        this.set(P.velocity, 0.7);
        this.set(P.attack, 0.001);
        this.set(P.sustain, 0);
        this.set(P.release, 1.5);
        this.set(FmP.indexSustain, 0.05);
        this.set(FmP.indexDecay, 2.5);
        this.set(FmP.ratio2, 7.07);
        this.set(FmP.index2, 0.6);
        this.set(FmP.index2Decay, 0.3);
        this.set(FmP.velToIndex, 0.6);
        this.set(FmP.detune, 4);
        this.cRatio = this.control("Ratio", FmP.ratio, 0.5, 8, 3.5);
        this.cIndex = this.control("Index", FmP.index, 0, 8, 3);
        this.cDecay = this.control("Decay", P.decay, 0.5, 12, 5, "s");
        this.addPreset("Glass", "Crystalline, inharmonic", "");
        this.addPreset("FM Bell", "The classic DX bell", "Ratio=1.4; Index=4; Decay=6");
        this.addPreset("Tines", "Bright, short, plucky", "Ratio=7; Index=1.6; Decay=2");
        this.addPreset("Gong", "Dark metal, long", "Ratio=1.41; Index=6.5; Decay=11; mix.reverb=0.5");
        this.actions = melodicActions();
    }

    preset(preset: CrystalBellPreset): void {
        this.applyPreset(<i32>preset);
    }
}
