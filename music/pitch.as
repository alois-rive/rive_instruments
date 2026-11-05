// Pitches: pitch classes, notes, intervals and tuning.
//
// A `Note` is a MIDI number (60 is middle C, C4) that may carry a fraction
// for microtones. Everything else in the music layer, chords, scales and
// progressions, builds on it.

export enum PitchClass {
    C = 0,
    Cs = 1,
    D = 2,
    Ds = 3,
    E = 4,
    F = 5,
    Fs = 6,
    G = 7,
    Gs = 8,
    A = 9,
    As = 10,
    B = 11,
}

// The flat spellings, for readability at call sites.
export namespace Flat {
    export const Db: PitchClass = PitchClass.Cs;
    export const Eb: PitchClass = PitchClass.Ds;
    export const Gb: PitchClass = PitchClass.Fs;
    export const Ab: PitchClass = PitchClass.Gs;
    export const Bb: PitchClass = PitchClass.As;
}

// Interval sizes in semitones.
export namespace Interval {
    export const unison: i32 = 0;
    export const minorSecond: i32 = 1;
    export const majorSecond: i32 = 2;
    export const minorThird: i32 = 3;
    export const majorThird: i32 = 4;
    export const perfectFourth: i32 = 5;
    export const tritone: i32 = 6;
    export const perfectFifth: i32 = 7;
    export const minorSixth: i32 = 8;
    export const majorSixth: i32 = 9;
    export const minorSeventh: i32 = 10;
    export const majorSeventh: i32 = 11;
    export const octave: i32 = 12;
    export const minorNinth: i32 = 13;
    export const ninth: i32 = 14;
    export const eleventh: i32 = 17;
    export const thirteenth: i32 = 21;
}

// Frequency of A4, the reference every `Note.frequency` is tuned to.
export namespace Tuning {
    export const a4: f64 = 440;
}

const SHARP_NAMES: StaticArray<string> = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];
const FLAT_NAMES: StaticArray<string> = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"];

// Wraps any integer into 0..11.
export function wrap12(value: i32): i32 {
    let m = value % 12;
    return m < 0 ? m + 12 : m;
}

export function pitchClassName(pc: PitchClass, flats: bool = false): string {
    return flats ? FLAT_NAMES[wrap12(<i32>pc)] : SHARP_NAMES[wrap12(<i32>pc)];
}

// Converts a MIDI number to Hz in twelve-tone equal temperament.
export function midiToHz(midi: f64): f64 {
    return Tuning.a4 * Math.pow(2, (midi - 69) / 12);
}

export function hzToMidi(hz: f64): f64 {
    return 69 + 12 * Math.log2(hz / Tuning.a4);
}

// Reads a letter name with accidentals ("C", "c#", "Eb", "F##", "Bbb") from
// `text` at `start`. Returns the pitch class offset, or -100 when there is no
// letter. `consumed` reports the characters read.
export class PitchParse {
    semitone: i32 = -100;
    consumed: i32 = 0;
}

export function parsePitchClass(text: string, start: i32 = 0): PitchParse {
    let result = new PitchParse();
    if (start >= text.length) {
        return result;
    }
    let letter = text.charCodeAt(start) | 0x20; // lower case
    let base: i32 = -100;
    if (letter == 0x63) base = 0; // c
    else if (letter == 0x64) base = 2; // d
    else if (letter == 0x65) base = 4; // e
    else if (letter == 0x66) base = 5; // f
    else if (letter == 0x67) base = 7; // g
    else if (letter == 0x61) base = 9; // a
    else if (letter == 0x62) base = 11; // b
    if (base == -100) {
        return result;
    }
    let i = start + 1;
    while (i < text.length) {
        let c = text.charCodeAt(i);
        if (c == 0x23 || c == 0x266F) {
            // '#' or '♯'
            base++;
        } else if (c == 0x62 || c == 0x266D) {
            // 'b' or '♭'
            base--;
        } else {
            break;
        }
        i++;
    }
    result.semitone = base;
    result.consumed = i - start;
    return result;
}

function isDigit(c: i32): bool {
    return c >= 0x30 && c <= 0x39;
}

// Reads an optional signed integer at `start`; `consumed` is 0 when absent.
export class IntParse {
    value: i32 = 0;
    consumed: i32 = 0;
}

export function parseInt32(text: string, start: i32): IntParse {
    let result = new IntParse();
    let i = start;
    let negative = false;
    if (i < text.length && text.charCodeAt(i) == 0x2D) {
        negative = true;
        i++;
    }
    let digits = 0;
    let value = 0;
    while (i < text.length && isDigit(text.charCodeAt(i))) {
        value = value * 10 + (text.charCodeAt(i) - 0x30);
        digits++;
        i++;
    }
    if (digits == 0) {
        return result;
    }
    result.value = negative ? -value : value;
    result.consumed = i - start;
    return result;
}

export class Note {
    // MIDI number; 60 is C4 (middle C), 69 is A4.
    midi: f64;

    constructor(midi: f64) {
        this.midi = midi;
    }

    // "C4", "c#3", "Eb5", "F##2", "B-1"; the octave defaults to 4.
    static parse(text: string): Note {
        let pitch = parsePitchClass(text, 0);
        if (pitch.semitone == -100) {
            throw new Error("not a note: '" + text + "'");
        }
        let octave = parseInt32(text, pitch.consumed);
        let oct = octave.consumed > 0 ? octave.value : 4;
        if (pitch.consumed + octave.consumed != text.length) {
            throw new Error("not a note: '" + text + "'");
        }
        return new Note(<f64>((oct + 1) * 12 + pitch.semitone));
    }

    static of(pc: PitchClass, octave: i32 = 4): Note {
        return new Note(<f64>((octave + 1) * 12 + <i32>pc));
    }

    static fromFrequency(hz: f64): Note {
        return new Note(hzToMidi(hz));
    }

    get pitchClass(): PitchClass {
        return <PitchClass>wrap12(<i32>Math.round(this.midi));
    }

    get octave(): i32 {
        return <i32>Math.floor(Math.round(this.midi) / 12) - 1;
    }

    get frequency(): f64 {
        return midiToHz(this.midi);
    }

    // "C#4"; microtones are rounded to the nearest semitone.
    get name(): string {
        return pitchClassName(this.pitchClass) + this.octave.toString();
    }

    nameWithFlats(): string {
        return pitchClassName(this.pitchClass, true) + this.octave.toString();
    }

    transpose(semitones: f64): Note {
        return new Note(this.midi + semitones);
    }

    up(semitones: f64): Note {
        return new Note(this.midi + semitones);
    }

    down(semitones: f64): Note {
        return new Note(this.midi - semitones);
    }

    octaveUp(count: i32 = 1): Note {
        return new Note(this.midi + 12 * count);
    }

    octaveDown(count: i32 = 1): Note {
        return new Note(this.midi - 12 * count);
    }

    // The same pitch class in another octave.
    inOctave(octave: i32): Note {
        return Note.of(this.pitchClass, octave);
    }

    // Semitones from this note up to `other` (negative when it is lower).
    intervalTo(other: Note): f64 {
        return other.midi - this.midi;
    }

    equals(other: Note): bool {
        return this.midi == other.midi;
    }

    toString(): string {
        return this.name;
    }
}

// Shorthand: `n("C4")`.
export function n(text: string): Note {
    return Note.parse(text);
}

// Parses a space separated list of notes: "C4 E4 G4".
export function notes(text: string): Array<Note> {
    let out = new Array<Note>();
    let parts = text.split(" ");
    for (let i = 0; i < parts.length; i++) {
        let part = parts[i];
        if (part.length > 0) {
            out.push(Note.parse(part));
        }
    }
    return out;
}
