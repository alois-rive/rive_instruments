// Time in music: durations in beats, tempo, meter, dynamics and step
// rhythms.
//
// Every duration in the API is a number of beats (a quarter note is 1 beat),
// so durations add, multiply and compare as plain numbers. `Tempo` turns
// beats into seconds.

export namespace Dur {
    export const whole: f64 = 4;
    export const half: f64 = 2;
    export const quarter: f64 = 1;
    export const eighth: f64 = 0.5;
    export const sixteenth: f64 = 0.25;
    export const thirtySecond: f64 = 0.125;

    // A dotted value lasts half as long again.
    export function dotted(beats: f64): f64 {
        return beats * 1.5;
    }

    // Three in the time of two.
    export function triplet(beats: f64): f64 {
        return beats * 2 / 3;
    }

    // `count` notes in the time of `inTimeOf` notes of the same value.
    export function tuplet(beats: f64, count: i32, inTimeOf: i32): f64 {
        return beats * <f64>inTimeOf / <f64>count;
    }

    export function bars(count: f64, meter: Meter = Meter.common): f64 {
        return count * meter.beatsPerBar;
    }
}

export class Meter {
    // Beats per bar as written (the top number) and the note value of a beat
    // (the bottom number).
    count: i32;
    unit: i32;

    constructor(count: i32, unit: i32) {
        this.count = count;
        this.unit = unit;
    }

    static common: Meter = new Meter(4, 4);
    static waltz: Meter = new Meter(3, 4);
    static compound: Meter = new Meter(6, 8);

    // Bar length in quarter-note beats: 4/4 is 4, 3/4 is 3, 6/8 is 3.
    get beatsPerBar(): f64 {
        return <f64>this.count * 4 / <f64>this.unit;
    }

    toString(): string {
        return this.count.toString() + "/" + this.unit.toString();
    }
}

export class Tempo {
    bpm: f64;

    constructor(bpm: f64) {
        this.bpm = bpm;
    }

    get secondsPerBeat(): f64 {
        return 60 / this.bpm;
    }

    seconds(beats: f64): f64 {
        return beats * 60 / this.bpm;
    }

    beats(seconds: f64): f64 {
        return seconds * this.bpm / 60;
    }
}

// Dynamics as note velocities, 0 to 1.
export namespace Velocity {
    export const ppp: f64 = 0.16;
    export const pp: f64 = 0.26;
    export const p: f64 = 0.38;
    export const mp: f64 = 0.52;
    export const mf: f64 = 0.66;
    export const f: f64 = 0.8;
    export const ff: f64 = 0.9;
    export const fff: f64 = 1.0;
}

// A step pattern such as "x..x ..x. X.o.": one character per step.
//
//   X  accent (1.0)        x  hit (0.8)       o  ghost note (0.4)
//   .  -  _  rest          spaces and bar lines '|' are ignored
//
// Each step's value is its velocity, 0 for a rest.
export class Rhythm {
    steps: Array<f64> = new Array<f64>();

    static parse(pattern: string): Rhythm {
        let rhythm = new Rhythm();
        for (let i = 0; i < pattern.length; i++) {
            let c = pattern.charCodeAt(i);
            if (c == 0x58) {
                rhythm.steps.push(1.0); // X
            } else if (c == 0x78) {
                rhythm.steps.push(0.8); // x
            } else if (c == 0x6F) {
                rhythm.steps.push(0.4); // o
            } else if (c == 0x2E || c == 0x2D || c == 0x5F) {
                rhythm.steps.push(0); // . - _
            } else if (c == 0x20 || c == 0x7C) {
                // space, |
            } else {
                throw new Error("bad rhythm step '" + String.fromCharCode(c) + "' in '" + pattern + "'");
            }
        }
        return rhythm;
    }

    // Evenly spread `hits` onsets over `steps` steps (Bjorklund), rotated by
    // `rotate` steps: euclid(3, 8) is "x..x..x.".
    static euclid(hits: i32, steps: i32, rotate: i32 = 0): Rhythm {
        let rhythm = new Rhythm();
        for (let i = 0; i < steps; i++) {
            let j = ((i + rotate) % steps + steps) % steps;
            let on = (j * hits) % steps < hits;
            rhythm.steps.push(on ? 0.8 : 0);
        }
        return rhythm;
    }

    get length(): i32 {
        return this.steps.length;
    }

    hitCount(): i32 {
        let count = 0;
        for (let i = 0; i < this.steps.length; i++) {
            if (this.steps[i] > 0) count++;
        }
        return count;
    }

    toString(): string {
        let out = "";
        for (let i = 0; i < this.steps.length; i++) {
            let v = this.steps[i];
            out += v >= 1 ? "X" : v >= 0.6 ? "x" : v > 0 ? "o" : ".";
        }
        return out;
    }
}
