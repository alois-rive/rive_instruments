// Keyboards: grand piano, electric piano, tonewheel organ.

import { Melodic, PlayContext, melodicActions } from "./instrument";
import { FmP, ModalP, Model, OrganP, P, Body } from "../engine/protocol";
import { Control } from "./instrument";
import { Note } from "../music/pitch";
import { Chord } from "../music/chord";
import { Dur, Velocity } from "../music/time";
import { progression } from "../music/scale";
import { Fx } from "../studio/score";

export enum PianoPreset {
    concertGrand,
    brightPop,
    upright,
    honkyTonk,
    felt,
    ballad,
}

// A modal piano: two slightly detuned strings per partial, a little
// inharmonicity, a hammer that brightens with velocity, a sustain pedal.
export class GrandPiano extends Melodic {
    cHardness: Control;
    cSustain: Control;
    cDamping: Control;
    cInharmonicity: Control;
    cDetune: Control;
    cRelease: Control;
    cPedal: Control;

    constructor() {
        super("Grand Piano", "Keys", Model.modal);
        this.summary = "Modal piano with a sustain pedal: play, chords, rolled chords, octaves, progressions.";
        this.set(P.gain, 0.95);
        this.set(P.velocity, 0.85);
        this.set(ModalP.body, <f64>Body.piano);
        this.cHardness = this.control("Hammer", ModalP.hardness, 0, 1, 0.45);
        this.cSustain = this.control("Sustain", ModalP.decayTime, 1, 14, 6, "s");
        this.cDamping = this.control("Damping", ModalP.damping, 0, 3, 1.1);
        this.cInharmonicity = this.control("Inharmonicity", ModalP.inharmonicity, 0, 4, 1);
        this.cDetune = this.control("String detune", ModalP.detune, 0, 6, 1.3, "ct");
        this.cRelease = this.control("Damper release", P.release, 0.05, 1.5, 0.3, "s");
        this.cPedal = this.choice("Pedal", ModalP.pedal, ["up", "down"], 0);
        this.addPreset("Concert Grand", "Balanced, long sustain", "");
        this.addPreset("Bright Pop", "Hard hammers, cuts through", "Hammer=0.85; Damping=1.4; Sustain=4.5; mix.reverb=0.15");
        this.addPreset("Upright", "Darker, shorter, woody", "Hammer=0.3; Sustain=3.2; Damping=1.8; String detune=2.2; Inharmonicity=1.6");
        this.addPreset("Honky-Tonk", "Detuned saloon piano", "Hammer=0.7; String detune=6; Sustain=3.5; Inharmonicity=2");
        this.addPreset("Felt", "Muted, intimate", "Hammer=0.08; Damping=2.4; Sustain=3; mix.lowpass=3500; mix.reverb=0.3");
        this.addPreset("Ballad", "Pedal down, big room", "Hammer=0.4; Sustain=10; Pedal=1; mix.reverb=0.42");
        this.actions = melodicActions();
        this.actions.push("Rolled chord");
        this.actions.push("Octaves");
        this.actions.push("Progression");
    }

    preset(preset: PianoPreset): void {
        this.applyPreset(<i32>preset);
    }

    // Brightness of the hammer, 0..1.
    get hammer(): f64 { return this.cHardness.value; }
    set hammer(value: f64) { this.setControl(this.cHardness, value); }

    // Seconds a low note rings with the key held.
    get sustain(): f64 { return this.cSustain.value; }
    set sustain(value: f64) { this.setControl(this.cSustain, value); }

    // Presses or lifts the sustain pedal at the cursor.
    pedal(down: bool): void {
        this.cPedal.value = down ? 1 : 0;
        this.automate(ModalP.pedal, down ? 1 : 0);
    }

    // A note doubled an octave up.
    octaves(note: Note, length: f64 = Dur.quarter, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        this.note(note.midi, length, velocity);
        this.note(note.midi + 12, length, velocity * 0.9);
        this.score.cursor += length;
    }

    // A left-hand bass note under a right-hand chord.
    stride(bass: Note, chord: Chord, length: f64 = Dur.half, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        this.note(bass.midi, length, velocity);
        let notes = chord.notes();
        for (let i = 0; i < notes.length; i++) {
            this.note(notes[i].midi, length, velocity * 0.85);
        }
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Octaves") {
            this.octaves(context.note(), context.length, context.velocity);
        } else if (name == "Progression") {
            let key = context.scale();
            let chords = progression("I vi IV V", key, context.octave);
            for (let i = 0; i < chords.length; i++) {
                let bass = chords[i].root.octaveDown();
                this.stride(bass, chords[i].invert(i % 2), Dur.half, context.velocity);
            }
        }
    }
}

export enum ElectricPianoPreset {
    tine,
    suitcase,
    dxBallad,
    wurly,
    lofi,
}

// FM electric piano: a bell-like tine over a warm body, stereo tremolo.
export class ElectricPiano extends Melodic {
    cBark: Control;
    cTine: Control;
    cTremolo: Control;
    cRate: Control;
    cDecay: Control;
    cRelease: Control;

    constructor() {
        super("Electric Piano", "Keys", Model.fm);
        this.summary = "Two-operator FM tine piano with autopan tremolo; good at comping chords.";
        this.set(P.gain, 1.0);
        this.set(P.velocity, 0.8);
        this.set(P.attack, 0.001);
        this.set(P.sustain, 0);
        this.set(FmP.ratio, 1);
        this.set(FmP.indexDecay, 1.4);
        this.set(FmP.indexSustain, 0.12);
        this.set(FmP.feedback, 0.05);
        this.set(FmP.ratio2, 14);
        this.set(FmP.index2Decay, 0.07);
        this.set(FmP.velToIndex, 1);
        this.set(FmP.detune, 3);
        this.cBark = this.control("Bark", FmP.index, 0, 5, 1.8);
        this.cTine = this.control("Tine", FmP.index2, 0, 4, 1.3);
        this.cTremolo = this.control("Tremolo", FmP.tremoloDepth, 0, 1, 0.3);
        this.cRate = this.control("Tremolo rate", FmP.tremoloRate, 0.5, 10, 4.2, "Hz");
        this.cDecay = this.control("Decay", P.decay, 0.5, 10, 4, "s");
        this.cRelease = this.control("Release", P.release, 0.05, 1.5, 0.3, "s");
        this.addPreset("Tine", "Classic mellow tine piano", "");
        this.addPreset("Suitcase", "Deep stereo tremolo", "Tremolo=0.7; Tremolo rate=5.2; Bark=2.4");
        this.addPreset("DX Ballad", "Glassy bell, chorus", "Bark=1.1; Tine=2.6; Tremolo=0; Decay=6; mix.chorus=0.45");
        this.addPreset("Wurly", "Reedy, barky, short", "Bark=3.8; Tine=0.4; Tremolo=0.25; Tremolo rate=6; Decay=2.2");
        this.addPreset("Lo-fi Keys", "Dusty and rolled off", "Bark=1.2; Tine=0.6; Tremolo=0.35; mix.lowpass=2800; mix.drive=0.25");
        this.actions = melodicActions();
        this.actions.push("Comp");
        this.actions.push("Stab");
    }

    preset(preset: ElectricPianoPreset): void {
        this.applyPreset(<i32>preset);
    }

    get tremolo(): f64 { return this.cTremolo.value; }
    set tremolo(value: f64) { this.setControl(this.cTremolo, value); }

    get bark(): f64 { return this.cBark.value; }
    set bark(value: f64) { this.setControl(this.cBark, value); }

    // A short, accented chord.
    stab(chord: Chord, length: f64 = Dur.eighth, velocity: f64 = Velocity.f): void {
        let effects = new Fx();
        effects.brightness = 0.4;
        this.together(chord.notes(), length * 0.6, velocity, effects);
        this.score.cursor += length * 0.4;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        let ninth = Chord.of(context.note(), context.quality).withInterval(14);
        if (name == "Comp") {
            this.comp(ninth, "x..x..x...x.x...", Dur.sixteenth, context.velocity);
        } else if (name == "Stab") {
            this.stab(ninth, Dur.quarter, context.velocity);
        }
    }
}

const REGISTRATIONS: StaticArray<string> = [
    "888000000", "888800000", "868000008", "008000000", "800000888", "888888888", "838000000",
];
const REGISTRATION_NAMES: StaticArray<string> = [
    "Jazz", "Gospel", "Ballad", "Flute", "Bright", "Full", "Soft",
];

export enum OrganPreset {
    jazz,
    gospel,
    rock,
    ballad,
    flute,
    bright,
}

// Nine-drawbar tonewheel organ with percussion, key click and a rotary
// speaker that switches between chorale and tremolo.
export class Organ extends Melodic {
    drawbars: Array<Control> = new Array<Control>();
    cRegistration: Control;
    cPercussion: Control;
    cPercussionDecay: Control;
    cClick: Control;
    cRotary: Control;
    cRotaryDepth: Control;

    constructor() {
        super("Organ", "Keys", Model.organ);
        this.summary = "Tonewheel organ: drawbar registrations, percussion, key click, slow/fast rotary.";
        this.set(P.gain, 0.6);
        this.set(P.velocity, 0);
        this.set(P.attack, 0.004);
        this.set(P.release, 0.06);
        this.set(OrganP.percussionHarmonic, 3);
        let names = ["Registration"];
        let options = new Array<string>();
        for (let i = 0; i < REGISTRATION_NAMES.length; i++) {
            options.push(REGISTRATION_NAMES[i] + " " + REGISTRATIONS[i]);
        }
        this.cRegistration = this.choice(names[0], -1, options, 0);
        let footages = ["16'", "5 1/3'", "8'", "4'", "2 2/3'", "2'", "1 3/5'", "1 1/3'", "1'"];
        for (let i = 0; i < 9; i++) {
            let c = this.control(footages[i], OrganP.drawbar + i, 0, 8, 0);
            c.step = 1;
            this.drawbars.push(c);
        }
        this.cPercussion = this.control("Percussion", OrganP.percussion, 0, 1, 0.5);
        this.cPercussionDecay = this.control("Perc decay", OrganP.percussionDecay, 0.1, 1.5, 0.45, "s");
        this.cClick = this.control("Key click", OrganP.click, 0, 1, 0.35);
        this.cRotary = this.choice("Rotary", -1, ["slow", "fast"], 0);
        this.cRotaryDepth = this.control("Rotary depth", OrganP.rotaryDepth, 0, 1, 0.35);
        this.registration(REGISTRATIONS[0]);
        this.rotary(false);
        this.addPreset("Jazz", "888000000, third percussion", "");
        this.addPreset("Gospel", "888800000, fast rotary", "Registration=1; Rotary=1; Percussion=0.3; Key click=0.5");
        this.addPreset("Rock", "Full and driven", "Registration=5; Percussion=0; Key click=0.6; Rotary=1; mix.drive=0.45");
        this.addPreset("Ballad", "Soft, slow rotary", "Registration=2; Percussion=0; Key click=0.1");
        this.addPreset("Flute", "A single 8' drawbar", "Registration=3; Percussion=0; Key click=0.2; Rotary depth=0.2");
        this.addPreset("Bright", "Top drawbars, sharp attack", "Registration=4; Percussion=0.8; Perc decay=0.25; Key click=0.7");
        this.actions = melodicActions();
        this.actions.push("Glissando");
        this.actions.push("Rotary fast");
        this.actions.push("Rotary slow");
    }

    preset(preset: OrganPreset): void {
        this.applyPreset(<i32>preset);
    }

    // Pulls the drawbars to a registration string of nine digits, 16' first:
    // registration("888000000").
    registration(digits: string): void {
        for (let i = 0; i < 9 && i < digits.length; i++) {
            let v = <f64>(digits.charCodeAt(i) - 0x30);
            this.setControl(this.drawbars[i], v);
        }
    }

    // Switches the rotary speaker between chorale (slow) and tremolo (fast).
    rotary(fast: bool): void {
        this.cRotary.value = fast ? 1 : 0;
        this.automate(OrganP.rotaryRate, fast ? 6.8 : 0.8);
    }

    override onControl(c: Control, value: f64): void {
        if (c == this.cRegistration) {
            this.registration(REGISTRATIONS[<i32>value]);
        } else if (c == this.cRotary) {
            this.rotary(value > 0.5);
        }
    }

    // The palm smeared over the white keys from one note to another.
    glissando(from: Note, to: Note, length: f64 = Dur.half, velocity: f64 = Velocity.mf): void {
        this.score.sync();
        let keys = new Array<f64>();
        let step = to.midi >= from.midi ? 1 : -1;
        let m = from.midi;
        while ((step > 0 && m <= to.midi) || (step < 0 && m >= to.midi)) {
            let pc = <i32>m % 12;
            let white = pc == 0 || pc == 2 || pc == 4 || pc == 5 || pc == 7 || pc == 9 || pc == 11;
            if (white) keys.push(m);
            m += <f64>step;
        }
        if (keys.length == 0) return;
        let each = length / <f64>keys.length;
        for (let i = 0; i < keys.length; i++) {
            this.note(keys[i], each * 1.5, velocity, null, 0, each * <f64>i);
        }
        this.score.cursor += length;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        if (this.performMelodic(name, context)) return;
        if (name == "Glissando") {
            this.glissando(context.note().octaveUp(), context.note().octaveDown(), Dur.half, context.velocity);
            this.chord(context.chord().inOctave(context.octave - 1), Dur.whole, context.velocity);
        } else if (name == "Rotary fast") {
            this.rotary(true);
        } else if (name == "Rotary slow") {
            this.rotary(false);
        }
    }
}
