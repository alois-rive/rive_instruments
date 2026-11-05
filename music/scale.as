// Scales and keys: modes, degrees, diatonic chords and roman-numeral
// progressions.

import { Note, PitchClass, parsePitchClass, pitchClassName, wrap12 } from "./pitch";
import { Chord, ChordQuality } from "./chord";

export enum ScaleType {
    major,
    naturalMinor,
    harmonicMinor,
    melodicMinor,
    dorian,
    phrygian,
    lydian,
    mixolydian,
    locrian,
    majorPentatonic,
    minorPentatonic,
    blues,
    wholeTone,
    chromatic,
    hirajoshi,
    inSen,
    hungarianMinor,
    phrygianDominant,
}

const SCALE_STEPS: StaticArray<StaticArray<i32>> = [
    [0, 2, 4, 5, 7, 9, 11],
    [0, 2, 3, 5, 7, 8, 10],
    [0, 2, 3, 5, 7, 8, 11],
    [0, 2, 3, 5, 7, 9, 11],
    [0, 2, 3, 5, 7, 9, 10],
    [0, 1, 3, 5, 7, 8, 10],
    [0, 2, 4, 6, 7, 9, 11],
    [0, 2, 4, 5, 7, 9, 10],
    [0, 1, 3, 5, 6, 8, 10],
    [0, 2, 4, 7, 9],
    [0, 3, 5, 7, 10],
    [0, 3, 5, 6, 7, 10],
    [0, 2, 4, 6, 8, 10],
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
    [0, 2, 3, 7, 8],
    [0, 1, 5, 7, 10],
    [0, 2, 3, 6, 7, 8, 11],
    [0, 1, 4, 5, 7, 8, 10],
];

const SCALE_NAMES: StaticArray<string> = [
    "major", "minor", "harmonic minor", "melodic minor", "dorian", "phrygian", "lydian",
    "mixolydian", "locrian", "major pentatonic", "minor pentatonic", "blues", "whole tone",
    "chromatic", "hirajoshi", "in sen", "hungarian minor", "phrygian dominant",
];

export function scaleTypeName(type: ScaleType): string {
    return SCALE_NAMES[<i32>type];
}

export function scaleTypeCount(): i32 {
    return SCALE_NAMES.length;
}

// Floor division that rounds toward negative infinity.
function floorDiv(a: i32, b: i32): i32 {
    let q = a / b;
    if ((a % b != 0) && ((a < 0) != (b < 0))) q--;
    return q;
}

export class Scale {
    tonic: PitchClass;
    type: ScaleType;

    constructor(tonic: PitchClass, type: ScaleType = ScaleType.major) {
        this.tonic = tonic;
        this.type = type;
    }

    static of(tonic: PitchClass, type: ScaleType = ScaleType.major): Scale {
        return new Scale(tonic, type);
    }

    // "C major", "D dorian", "F# minor pentatonic", "Bb blues".
    static parse(text: string): Scale {
        let pitch = parsePitchClass(text, 0);
        if (pitch.semitone == -100) {
            throw new Error("not a scale: '" + text + "'");
        }
        let name = text.substring(pitch.consumed).trim().toLowerCase();
        if (name.length == 0) name = "major";
        if (name == "m" || name == "aeolian" || name == "natural minor") name = "minor";
        if (name == "ionian") name = "major";
        for (let i = 0; i < SCALE_NAMES.length; i++) {
            if (SCALE_NAMES[i] == name) {
                return new Scale(<PitchClass>wrap12(pitch.semitone), <ScaleType>i);
            }
        }
        throw new Error("unknown scale type '" + name + "'");
    }

    get name(): string {
        return pitchClassName(this.tonic) + " " + scaleTypeName(this.type);
    }

    // Semitone offsets of each degree above the tonic.
    get steps(): StaticArray<i32> {
        return SCALE_STEPS[<i32>this.type];
    }

    get size(): i32 {
        return this.steps.length;
    }

    // The note on a 1-based degree, with degree 1 in `octave`. Degrees past
    // the scale climb into the next octaves (8 is the tonic an octave up in
    // a 7-note scale) and 0 or below go down (0 is the degree under the
    // tonic).
    degree(degree: i32, octave: i32 = 4): Note {
        let steps = this.steps;
        let size = steps.length;
        let index = degree - 1;
        let octaves = floorDiv(index, size);
        let within = index - octaves * size;
        let midi = (octave + 1 + octaves) * 12 + <i32>this.tonic + steps[within];
        return new Note(<f64>midi);
    }

    // Every degree from 1 to the octave, upwards.
    notes(octave: i32 = 4, includeOctave: bool = false): Array<Note> {
        let out = new Array<Note>();
        let count = this.size + (includeOctave ? 1 : 0);
        for (let d = 1; d <= count; d++) {
            out.push(this.degree(d, octave));
        }
        return out;
    }

    contains(note: Note): bool {
        return this.degreeOf(note) > 0;
    }

    // 1-based degree of the note's pitch class, or 0 when it is outside.
    degreeOf(note: Note): i32 {
        let offset = wrap12(<i32>Math.round(note.midi) - <i32>this.tonic);
        let steps = this.steps;
        for (let i = 0; i < steps.length; i++) {
            if (steps[i] == offset) return i + 1;
        }
        return 0;
    }

    // The scale note closest to `note` (ties go down).
    quantize(note: Note): Note {
        let midi = <i32>Math.round(note.midi);
        for (let distance = 0; distance < 12; distance++) {
            let below = new Note(<f64>(midi - distance));
            if (this.contains(below)) return below;
            let above = new Note(<f64>(midi + distance));
            if (this.contains(above)) return above;
        }
        return note;
    }

    // A chord stacked in thirds from a degree, using only scale notes: size
    // 3 is a triad, 4 a seventh chord, 5 a ninth chord.
    chord(degree: i32, size: i32 = 3, octave: i32 = 4): Chord {
        let chordNotes = new Array<Note>();
        for (let i = 0; i < size; i++) {
            chordNotes.push(this.degree(degree + i * 2, octave));
        }
        return Chord.fromNotes(chordNotes);
    }

    // The diatonic triads (or sevenths) on every degree.
    chords(size: i32 = 3, octave: i32 = 4): Array<Chord> {
        let out = new Array<Chord>();
        for (let d = 1; d <= this.size; d++) {
            out.push(this.chord(d, size, octave));
        }
        return out;
    }

    // A walk along the scale between two degrees, both included.
    run(fromDegree: i32, toDegree: i32, octave: i32 = 4): Array<Note> {
        let out = new Array<Note>();
        let step = toDegree >= fromDegree ? 1 : -1;
        let d = fromDegree;
        while (true) {
            out.push(this.degree(d, octave));
            if (d == toDegree) break;
            d += step;
        }
        return out;
    }

    // The same scale on another tonic.
    transpose(semitones: i32): Scale {
        return new Scale(<PitchClass>wrap12(<i32>this.tonic + semitones), this.type);
    }

    // The relative minor of a major scale and the relative major of a minor.
    relative(): Scale {
        if (this.type == ScaleType.major) return new Scale(<PitchClass>wrap12(<i32>this.tonic + 9), ScaleType.naturalMinor);
        if (this.type == ScaleType.naturalMinor) return new Scale(<PitchClass>wrap12(<i32>this.tonic + 3), ScaleType.major);
        return this;
    }

    toString(): string {
        return this.name;
    }
}

// Shorthand: `scale("D dorian")`.
export function scale(text: string): Scale {
    return Scale.parse(text);
}

const NUMERALS: StaticArray<string> = ["vii", "iii", "vi", "iv", "ii", "v", "i"];
const NUMERAL_VALUES: StaticArray<i32> = [7, 3, 6, 4, 2, 5, 1];

// One roman numeral ("V7", "ii", "bVII", "vii°", "IVmaj7", "iiø7") as a
// chord in `key`. Upper case is major, lower case minor; a leading b or #
// moves the root; suffixes: 7, maj7, °/dim, °7, ø7, +, sus2, sus4, 9, 6.
export function numeral(text: string, key: Scale, octave: i32 = 4): Chord {
    let i = 0;
    let shift = 0;
    while (i < text.length) {
        let c = text.charCodeAt(i);
        if (c == 0x62) shift--;
        else if (c == 0x23) shift++;
        else break;
        i++;
    }
    let lower = text.substring(i).toLowerCase();
    let degree = 0;
    let length = 0;
    for (let k = 0; k < NUMERALS.length; k++) {
        if (lower.startsWith(NUMERALS[k])) {
            degree = NUMERAL_VALUES[k];
            length = NUMERALS[k].length;
            break;
        }
    }
    if (degree == 0) {
        throw new Error("not a roman numeral: '" + text + "'");
    }
    let upper = text.charCodeAt(i) < 0x60;
    let suffix = text.substring(i + length);
    // Accidentals count from the parallel major, so bVII is G in A minor as
    // in A major; a plain numeral is the key's own degree.
    let reference = i > 0 ? new Scale(key.tonic, ScaleType.major) : key;
    let root = reference.degree(degree, octave).transpose(<f64>shift);
    let quality = upper ? ChordQuality.major : ChordQuality.minor;
    if (suffix == "") {
        // Triad from case alone.
    } else if (suffix == "7") {
        quality = upper ? ChordQuality.dominant7 : ChordQuality.minor7;
    } else if (suffix == "maj7" || suffix == "M7") {
        quality = upper ? ChordQuality.major7 : ChordQuality.minorMajor7;
    } else if (suffix == "°" || suffix == "o" || suffix == "dim") {
        quality = ChordQuality.diminished;
    } else if (suffix == "°7" || suffix == "o7" || suffix == "dim7") {
        quality = ChordQuality.diminished7;
    } else if (suffix == "ø" || suffix == "ø7" || suffix == "m7b5") {
        quality = ChordQuality.halfDiminished7;
    } else if (suffix == "+") {
        quality = ChordQuality.augmented;
    } else if (suffix == "sus2") {
        quality = ChordQuality.sus2;
    } else if (suffix == "sus4" || suffix == "sus") {
        quality = ChordQuality.sus4;
    } else if (suffix == "9") {
        quality = upper ? ChordQuality.dominant9 : ChordQuality.minor9;
    } else if (suffix == "6") {
        quality = upper ? ChordQuality.major6 : ChordQuality.minor6;
    } else {
        throw new Error("unknown numeral suffix '" + suffix + "' in '" + text + "'");
    }
    return Chord.of(root, quality);
}

// A progression of roman numerals in a key: "I V vi IV", "ii7 V7 Imaj7".
export function progression(numerals: string, key: Scale, octave: i32 = 4): Array<Chord> {
    let out = new Array<Chord>();
    let parts = numerals.split(" ");
    for (let i = 0; i < parts.length; i++) {
        let part = parts[i];
        if (part.length > 0 && part != "|" && part != "-") {
            out.push(numeral(part, key, octave));
        }
    }
    return out;
}
