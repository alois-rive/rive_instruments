// Drums: a synthesized kit with fifteen pieces, step patterns and grooves.
//
// Unlike pitched instruments, `hit` and `pattern` write at the cursor without
// moving it, so pieces layer naturally; `beat`, `groove`, `fill` and `rest`
// move the cursor on.
//
//   drums.beat("kick: x...x... snare: ....x... hat: x.x.x.x.", Dur.sixteenth);
//   drums.groove(Groove.funk, 2);
//   drums.fill(Dur.whole);

import { Control, Instrument, PlayContext } from "./instrument";
import { DrumP, Model, P, Piece } from "../engine/protocol";
import { Dur, Rhythm, Velocity } from "../music/time";
import { Fx } from "../studio/score";

const PIECE_NAMES: StaticArray<string> = [
    "kick", "snare", "rim", "clap", "hat", "open", "lowTom", "midTom", "highTom", "crash", "ride",
    "cowbell", "shaker", "tambourine", "clave",
];

// Pan of each piece as seen from the drummer's seat.
const PIECE_PAN: StaticArray<f64> = [
    0, -0.05, -0.1, 0.05, -0.3, -0.3, 0.35, 0.15, -0.15, -0.45, 0.45, 0.2, 0.25, -0.25, 0.1,
];

export function pieceName(piece: i32): string {
    return piece >= 0 && piece < PIECE_NAMES.length ? PIECE_NAMES[piece] : "?";
}

// A piece by name: kick, snare, rim, clap, hat (closedHat), open (openHat),
// lowTom, midTom, highTom, crash, ride, cowbell, shaker, tambourine, clave.
export function pieceNamed(name: string): i32 {
    if (name == "closedHat" || name == "hh") return Piece.closedHat;
    if (name == "openHat" || name == "oh") return Piece.openHat;
    if (name == "bd") return Piece.kick;
    if (name == "sd") return Piece.snare;
    if (name == "tamb") return Piece.tambourine;
    for (let i = 0; i < PIECE_NAMES.length; i++) {
        if (PIECE_NAMES[i] == name) return i;
    }
    throw new Error("unknown drum piece '" + name + "'");
}

// Groove presets: one bar each, in the step notation of `DrumKit.beat`.
export namespace Groove {
    export const rock: string = "kick: x.......x.x..... snare: ....x.......x... hat: x.x.x.x.x.x.x.x.";
    export const funk: string = "kick: x..x..x...x..x.. snare: ....X..o.o..X..o hat: xxxxxxxxxxxxxx.x open: ..............x.";
    export const bossa: string = "kick: x..xx..xx..xx..x rim: x..x..x...x..x.. hat: oooooooooooooooo";
    export const house: string = "kick: x...x...x...x... clap: ....x.......x... hat: xxxxxxxxxxxxxxxx open: ..x...x...x...x.";
    export const halfTime: string = "kick: x.....x...x..... snare: ........X....... hat: x.xxx.x.x.xxx.xx";
    export const shuffle: string = "kick: x.....x.x... snare: ...x.....x.. ride: x.xx.xx.xx.x";
    export const reggae: string = "kick: ........x....... rim: ........x....... hat: ..x...x...x...x.";
    export const waltz: string = "kick: x........... snare: ....o...o... hat: x...x...x...";

    // Steps per beat each preset is written in.
    export function stepsPerBeat(groove: string): f64 {
        return groove == shuffle ? 3 : 4;
    }
}

// Kits for both drum instruments, acoustic and electronic.
export enum DrumPreset {
    studio,
    jazz,
    rock,
    lofi,
    tr808,
    tr909,
    trap,
}

export class DrumKit extends Instrument {
    cTune: Control;
    cDecay: Control;
    cTone: Control;
    cPunch: Control;
    cSnappy: Control;
    cBoom: Control;
    // Swing: how late every second step lands, 0..0.5 of a step.
    swing: f64 = 0;

    constructor(name: string = "Drum Kit", boom: f64 = 0, punch: f64 = 0.45) {
        super(name, "Drums", Model.drum);
        this.summary = "Synthesized kit, 15 pieces: hits, step patterns, grooves, fills, rolls and flams.";
        this.set(P.gain, 0.9);
        this.set(P.velocity, 0.85);
        this.cTune = this.control("Tune", DrumP.tune, -12, 12, 0, "st");
        this.cDecay = this.control("Decay", DrumP.decayScale, 0.3, 2.5, 1);
        this.cTone = this.control("Tone", DrumP.tone, 0, 1, 0.5);
        this.cPunch = this.control("Punch", DrumP.punch, 0, 1, punch);
        this.cSnappy = this.control("Snares", DrumP.snappy, 0, 1, 0.6);
        this.cBoom = this.control("Boom", DrumP.boom, 0, 1, boom);
        // Every kit sets all six controls, so both instruments land on the
        // same sound whatever their own defaults.
        this.addPreset("Studio Kit", "Tight acoustic kit",
            "Tune=0; Decay=1; Tone=0.5; Punch=0.45; Snares=0.6; Boom=0");
        this.addPreset("Jazz Kit", "Tuned up, light and open",
            "Tune=3; Decay=0.75; Tone=0.65; Punch=0.2; Snares=0.4; Boom=0; mix.reverb=0.2");
        this.addPreset("Rock Kit", "Big, low, punchy",
            "Tune=-2; Decay=1.3; Tone=0.55; Punch=0.85; Snares=0.85; Boom=0.1; mix.reverb=0.22");
        this.addPreset("Lo-fi", "Dusty and boxy",
            "Tune=-1; Decay=0.8; Tone=0.2; Punch=0.3; Snares=0.5; Boom=0.1; mix.lowpass=4500; mix.drive=0.2");
        this.addPreset("808", "Booming kick, crisp clap",
            "Tune=0; Decay=1.2; Tone=0.35; Punch=0.15; Snares=0.35; Boom=0.75");
        this.addPreset("909", "Punchy house machine",
            "Tune=1; Decay=0.9; Tone=0.65; Punch=0.75; Snares=0.65; Boom=0.25");
        this.addPreset("Trap", "Long sub kick, sharp hats",
            "Tune=-3; Decay=1.5; Tone=0.6; Punch=0.3; Snares=0.5; Boom=1");
        this.actions.push("Kick");
        this.actions.push("Snare");
        this.actions.push("Hi-hat");
        this.actions.push("Rock");
        this.actions.push("Funk");
        this.actions.push("Bossa");
        this.actions.push("House");
        this.actions.push("Half-time");
        this.actions.push("Fill");
        this.actions.push("Snare roll");
    }

    preset(preset: DrumPreset): void {
        this.applyPreset(<i32>preset);
    }

    get tune(): f64 { return this.cTune.value; }
    set tune(value: f64) { this.setControl(this.cTune, value); }

    // One piece at the cursor (plus `offset` beats); the cursor stays.
    hit(piece: i32, velocity: f64 = Velocity.f, offset: f64 = 0): void {
        this.score.sync();
        this.strike(piece, velocity, offset);
    }

    strike(piece: i32, velocity: f64, offset: f64): void {
        let e = new Fx();
        e.panOffset = PIECE_PAN[piece % PIECE_PAN.length];
        this.note(60, Dur.quarter, velocity, e, piece, offset);
    }

    // A grace stroke just before the main one.
    flam(piece: i32, velocity: f64 = Velocity.f): void {
        this.score.sync();
        this.strike(piece, velocity * 0.45, -0.04);
        this.strike(piece, velocity, 0);
    }

    // One piece on every hit of a step pattern ("x..x..x.", see `Rhythm`),
    // `step` beats apart, from the cursor. The cursor stays.
    pattern(piece: i32, steps: string, step: f64 = Dur.sixteenth, velocity: f64 = Velocity.f): void {
        this.score.sync();
        this.writeRhythm(piece, Rhythm.parse(steps), step, velocity);
    }

    writeRhythm(piece: i32, rhythm: Rhythm, step: f64, velocity: f64): void {
        for (let i = 0; i < rhythm.steps.length; i++) {
            let hit = rhythm.steps[i];
            if (hit <= 0) continue;
            let late = i % 2 == 1 ? this.swing * step : 0;
            this.strike(piece, velocity * hit, step * <f64>i + late);
        }
    }

    // Several rows at once, each "name: steps", then moves the cursor past
    // the longest row:
    //   beat("kick: x...x... snare: ....x... hat: xxxxxxxx", Dur.eighth)
    beat(rows: string, step: f64 = Dur.sixteenth, velocity: f64 = Velocity.f): void {
        this.score.sync();
        let tokens = rows.split(" ");
        let piece = -1;
        let longest = 0;
        let steps = "";
        for (let i = 0; i <= tokens.length; i++) {
            let token = i < tokens.length ? tokens[i] : "";
            let isName = token.endsWith(":");
            if (i == tokens.length || isName) {
                if (piece >= 0 && steps.length > 0) {
                    let rhythm = Rhythm.parse(steps);
                    this.writeRhythm(piece, rhythm, step, velocity);
                    longest = max<i32>(longest, rhythm.length);
                }
                steps = "";
                if (isName) piece = pieceNamed(token.substring(0, token.length - 1));
            } else {
                steps += token;
            }
        }
        this.score.cursor += step * <f64>longest;
    }

    // A groove preset (see `Groove`) for `bars` bars.
    groove(preset: string, bars: i32 = 1, velocity: f64 = Velocity.f): void {
        let step = 1 / Groove.stepsPerBeat(preset);
        for (let b = 0; b < bars; b++) {
            this.beat(preset, step, velocity);
        }
    }

    // A tom fill down the kit over `length` beats, ending on a crash.
    fill(length: f64 = Dur.whole, velocity: f64 = Velocity.f): void {
        this.score.sync();
        let strokes = <i32>Math.max(4, Math.round(length * 4));
        let step = length / <f64>strokes;
        for (let i = 0; i < strokes; i++) {
            let t = <f64>i / <f64>strokes;
            let piece = t < 0.25 ? Piece.snare : t < 0.5 ? Piece.highTom : t < 0.75 ? Piece.midTom : Piece.lowTom;
            this.strike(piece, velocity * (0.75 + 0.25 * t), step * <f64>i);
        }
        this.score.cursor += length;
        this.strike(Piece.crash, velocity, 0);
        this.strike(Piece.kick, velocity, 0);
    }

    // A roll: `rate` strokes per beat for `length` beats, crescendo.
    roll(piece: i32, length: f64 = Dur.whole, rate: f64 = 8, from: f64 = Velocity.p, to: f64 = Velocity.ff): void {
        this.score.sync();
        let strokes = <i32>Math.max(1, Math.round(length * rate));
        let step = length / <f64>strokes;
        for (let i = 0; i < strokes; i++) {
            let t = <f64>i / <f64>strokes;
            this.strike(piece, from + (to - from) * t, step * <f64>i);
        }
        this.score.cursor += length;
    }

    // The lab's keyboard: consecutive keys play consecutive pieces.
    override pressKey(midi: f64, velocity: f64): i32 {
        let piece = ((<i32>midi - 48) % Piece.count + Piece.count) % Piece.count;
        this.hit(piece, velocity);
        return -1;
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        let v = context.velocity;
        if (name == "Kick") this.hit(Piece.kick, v);
        else if (name == "Snare") this.hit(Piece.snare, v);
        else if (name == "Hi-hat") this.hit(Piece.closedHat, v);
        else if (name == "Rock") this.groove(Groove.rock, 2, v);
        else if (name == "Funk") this.groove(Groove.funk, 2, v);
        else if (name == "Bossa") this.groove(Groove.bossa, 2, v);
        else if (name == "House") this.groove(Groove.house, 2, v);
        else if (name == "Half-time") this.groove(Groove.halfTime, 2, v);
        else if (name == "Fill") this.fill(Dur.whole, v);
        else if (name == "Snare roll") this.roll(Piece.snare, Dur.whole, 8, Velocity.pp, v);
    }
}

// The 808-style machine: long booming kick, crisp clap, tight hats.
export class DrumMachine extends DrumKit {
    constructor() {
        super("Drum Machine", 0.75, 0.15);
        this.summary = "808-style machine: booming kick, claps, cowbell; the same patterns as the kit.";
        this.preset(DrumPreset.tr808);
        this.actions = new Array<string>();
        this.actions.push("Kick");
        this.actions.push("Clap");
        this.actions.push("Cowbell");
        this.actions.push("House");
        this.actions.push("Half-time");
        this.actions.push("Electro");
        this.actions.push("Fill");
    }

    override perform(action: i32, context: PlayContext): void {
        if (action < 0 || action >= this.actions.length) return;
        let name = this.actions[action];
        let v = context.velocity;
        if (name == "Kick") this.hit(Piece.kick, v);
        else if (name == "Clap") this.hit(Piece.clap, v);
        else if (name == "Cowbell") this.hit(Piece.cowbell, v);
        else if (name == "House") this.groove(Groove.house, 2, v);
        else if (name == "Half-time") this.groove(Groove.halfTime, 2, v);
        else if (name == "Electro") {
            this.beat("kick: x..x..x...x..... clap: ....x.......x... hat: x.xxx.xxx.xxx.x. cowbell: ..x.....x.....x.", Dur.sixteenth, v);
            this.beat("kick: x..x..x...x..x.x clap: ....x.......x.xx hat: x.xxx.xxx.xxx.x. cowbell: ..x.....x.....x.", Dur.sixteenth, v);
        } else if (name == "Fill") this.fill(Dur.whole, v);
    }
}
