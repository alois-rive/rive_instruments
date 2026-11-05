// Chords: qualities, symbols ("Am7", "F#m7b5/C"), inversions and voicings.

import { Note, PitchClass, parsePitchClass, pitchClassName, wrap12 } from "./pitch";

export enum ChordQuality {
    major,
    minor,
    diminished,
    augmented,
    sus2,
    sus4,
    power,
    major6,
    minor6,
    dominant7,
    major7,
    minor7,
    minorMajor7,
    halfDiminished7,
    diminished7,
    augmented7,
    sevenSus4,
    add9,
    sixNine,
    dominant9,
    major9,
    minor9,
    dominant7Flat9,
    dominant11,
    minor11,
    dominant13,
    major13,
    // Built from arbitrary intervals, see `Chord.fromIntervals`.
    custom,
}

// Intervals above the root, per quality, in the enum's order.
const QUALITY_INTERVALS: StaticArray<StaticArray<i32>> = [
    [0, 4, 7],
    [0, 3, 7],
    [0, 3, 6],
    [0, 4, 8],
    [0, 2, 7],
    [0, 5, 7],
    [0, 7],
    [0, 4, 7, 9],
    [0, 3, 7, 9],
    [0, 4, 7, 10],
    [0, 4, 7, 11],
    [0, 3, 7, 10],
    [0, 3, 7, 11],
    [0, 3, 6, 10],
    [0, 3, 6, 9],
    [0, 4, 8, 10],
    [0, 5, 7, 10],
    [0, 4, 7, 14],
    [0, 4, 7, 9, 14],
    [0, 4, 7, 10, 14],
    [0, 4, 7, 11, 14],
    [0, 3, 7, 10, 14],
    [0, 4, 7, 10, 13],
    [0, 7, 10, 14, 17],
    [0, 3, 7, 10, 14, 17],
    [0, 4, 10, 14, 21],
    [0, 4, 11, 14, 21],
    [0],
];

// The canonical suffix printed for each quality.
const QUALITY_SUFFIX: StaticArray<string> = [
    "", "m", "dim", "aug", "sus2", "sus4", "5", "6", "m6", "7", "maj7", "m7", "mMaj7",
    "m7b5", "dim7", "aug7", "7sus4", "add9", "6/9", "9", "maj9", "m9", "7b9", "11", "m11",
    "13", "maj13", "?",
];

// Every suffix the parser accepts, with the quality it names. Longest match
// wins, so "m7b5" is never read as "m7".
const SUFFIXES: StaticArray<string> = [
    "", "M", "maj", "m", "min", "-", "dim", "°", "o", "aug", "+", "sus2", "sus4", "sus",
    "5", "6", "M6", "m6", "min6", "7", "dom7", "maj7", "M7", "Δ", "Δ7", "m7", "min7", "-7",
    "mMaj7", "m(maj7)", "mM7", "m7b5", "ø", "ø7", "-7b5", "dim7", "°7", "o7", "aug7", "+7",
    "7#5", "7sus4", "7sus", "add9", "add2", "6/9", "69", "9", "maj9", "M9", "m9", "min9",
    "7b9", "11", "m11", "min11", "13", "maj13", "M13",
];
const SUFFIX_QUALITY: StaticArray<ChordQuality> = [
    ChordQuality.major, ChordQuality.major, ChordQuality.major, ChordQuality.minor,
    ChordQuality.minor, ChordQuality.minor, ChordQuality.diminished, ChordQuality.diminished,
    ChordQuality.diminished, ChordQuality.augmented, ChordQuality.augmented, ChordQuality.sus2,
    ChordQuality.sus4, ChordQuality.sus4, ChordQuality.power, ChordQuality.major6,
    ChordQuality.major6, ChordQuality.minor6, ChordQuality.minor6, ChordQuality.dominant7,
    ChordQuality.dominant7, ChordQuality.major7, ChordQuality.major7, ChordQuality.major7,
    ChordQuality.major7, ChordQuality.minor7, ChordQuality.minor7, ChordQuality.minor7,
    ChordQuality.minorMajor7, ChordQuality.minorMajor7, ChordQuality.minorMajor7,
    ChordQuality.halfDiminished7, ChordQuality.halfDiminished7, ChordQuality.halfDiminished7,
    ChordQuality.halfDiminished7, ChordQuality.diminished7, ChordQuality.diminished7,
    ChordQuality.diminished7, ChordQuality.augmented7, ChordQuality.augmented7,
    ChordQuality.augmented7, ChordQuality.sevenSus4, ChordQuality.sevenSus4, ChordQuality.add9,
    ChordQuality.add9, ChordQuality.sixNine, ChordQuality.sixNine, ChordQuality.dominant9,
    ChordQuality.major9, ChordQuality.major9, ChordQuality.minor9, ChordQuality.minor9,
    ChordQuality.dominant7Flat9, ChordQuality.dominant11, ChordQuality.minor11,
    ChordQuality.minor11, ChordQuality.dominant13, ChordQuality.major13, ChordQuality.major13,
];

export function qualityIntervals(quality: ChordQuality): Array<i32> {
    let table = QUALITY_INTERVALS[<i32>quality];
    let out = new Array<i32>(table.length);
    for (let i = 0; i < table.length; i++) {
        out[i] = table[i];
    }
    return out;
}

export function qualitySuffix(quality: ChordQuality): string {
    return QUALITY_SUFFIX[<i32>quality];
}

// Names the quality whose intervals match, or `custom`.
export function qualityOf(intervals: Array<i32>): ChordQuality {
    for (let q = 0; q < <i32>ChordQuality.custom; q++) {
        let table = QUALITY_INTERVALS[q];
        if (table.length != intervals.length) continue;
        let same = true;
        for (let i = 0; i < table.length; i++) {
            if (table[i] != intervals[i]) {
                same = false;
                break;
            }
        }
        if (same) return <ChordQuality>q;
    }
    return ChordQuality.custom;
}

export class Chord {
    // The root, with its octave: the chord is voiced upwards from it.
    root: Note;
    quality: ChordQuality;
    // Semitones above the root, ascending, the root's 0 first.
    intervals: Array<i32>;
    // 0 is root position, 1 puts the lowest note up an octave, and so on.
    inversion: i32 = 0;
    // A slash bass ("C/G"), played below the chord.
    bass: Note? = null;

    constructor(root: Note, quality: ChordQuality) {
        this.root = root;
        this.quality = quality;
        this.intervals = qualityIntervals(quality);
    }

    static of(root: Note, quality: ChordQuality = ChordQuality.major): Chord {
        return new Chord(root, quality);
    }

    static fromIntervals(root: Note, intervals: Array<i32>): Chord {
        let sorted = intervals.slice(0);
        sorted.sort((a: i32, b: i32): i32 => a - b);
        let chord = new Chord(root, qualityOf(sorted));
        chord.intervals = sorted;
        return chord;
    }

    // Names a set of notes. When the notes are an inversion of a known
    // chord ("E4 G4 C5"), the result is that chord (C) with the inversion
    // that voices it; otherwise the lowest note is the root.
    static fromNotes(notes: Array<Note>): Chord {
        if (notes.length == 0) {
            throw new Error("a chord needs at least one note");
        }
        let lowest = notes[0];
        for (let i = 1; i < notes.length; i++) {
            if (notes[i].midi < lowest.midi) lowest = notes[i];
        }
        let intervals = new Array<i32>();
        for (let i = 0; i < notes.length; i++) {
            let step = <i32>Math.round(notes[i].midi - lowest.midi);
            if (!intervals.includes(step)) intervals.push(step);
        }
        let direct = Chord.fromIntervals(lowest, intervals);
        if (direct.quality != ChordQuality.custom) {
            return direct;
        }
        // Try every other note as the root, folding the set into one octave.
        for (let r = 0; r < notes.length; r++) {
            let root = notes[r];
            let folded = new Array<i32>();
            for (let i = 0; i < notes.length; i++) {
                let step = wrap12(<i32>Math.round(notes[i].midi - root.midi));
                if (!folded.includes(step)) folded.push(step);
            }
            let candidate = Chord.fromIntervals(root, folded);
            if (candidate.quality == ChordQuality.custom) continue;
            // Voice it from the bass note: the inversion whose lowest
            // chord tone is the lowest note given.
            let bassStep = wrap12(<i32>Math.round(lowest.midi - root.midi));
            let inversion = candidate.intervals.indexOf(bassStep);
            let rootMidi = lowest.midi - <f64>bassStep;
            let result = Chord.fromIntervals(new Note(rootMidi), folded);
            result.inversion = inversion < 0 ? 0 : inversion;
            return result;
        }
        return direct;
    }

    // Parses a chord symbol: root, accidentals, quality suffix and an
    // optional slash bass. "C", "Am", "F#m7b5", "Bbmaj7", "Dsus4", "G7/B",
    // "Cmaj9". The root sits in `octave` (4 by default), the bass below it.
    static parse(symbol: string, octave: i32 = 4): Chord {
        let pitch = parsePitchClass(symbol, 0);
        if (pitch.semitone == -100) {
            throw new Error("not a chord: '" + symbol + "'");
        }
        let rest = symbol.substring(pitch.consumed);
        let slash = rest.lastIndexOf("/");
        let bassText = "";
        // "6/9" is a suffix, not a slash chord.
        if (slash >= 0 && !(rest.substring(slash - 1, slash + 2) == "6/9")) {
            bassText = rest.substring(slash + 1);
            rest = rest.substring(0, slash);
        }
        let match = -1;
        for (let i = 0; i < SUFFIXES.length; i++) {
            if (SUFFIXES[i] == rest) {
                match = i;
                break;
            }
        }
        if (match < 0) {
            throw new Error("unknown chord quality '" + rest + "' in '" + symbol + "'");
        }
        let root = new Note(<f64>((octave + 1) * 12 + pitch.semitone));
        let chord = new Chord(root, SUFFIX_QUALITY[match]);
        if (bassText.length > 0) {
            let bass = parsePitchClass(bassText, 0);
            if (bass.semitone == -100 || bass.consumed != bassText.length) {
                throw new Error("bad slash bass '" + bassText + "' in '" + symbol + "'");
            }
            // The bass sits below the root, within an octave.
            let below = wrap12(<i32>root.midi - bass.semitone);
            chord.bass = new Note(root.midi - <f64>(below == 0 ? 12 : below));
        }
        return chord;
    }

    get name(): string {
        let text = pitchClassName(this.root.pitchClass) + qualitySuffix(this.quality);
        let bass = this.bass;
        if (bass != null) {
            text += "/" + pitchClassName(bass.pitchClass);
        }
        return text;
    }

    get size(): i32 {
        return this.intervals.length;
    }

    // The voiced notes, low to high: inversion applied, slash bass first.
    notes(): Array<Note> {
        let out = new Array<Note>();
        let bass = this.bass;
        if (bass != null) {
            out.push(bass);
        }
        let count = this.intervals.length;
        let inv = this.inversion % count;
        for (let i = 0; i < count; i++) {
            let k = i + inv;
            let lift = k >= count ? 12 * (k / count) : 0;
            out.push(this.root.transpose(<f64>(this.intervals[k % count] + lift)));
        }
        return out;
    }

    pitchClasses(): Array<PitchClass> {
        let out = new Array<PitchClass>();
        for (let i = 0; i < this.intervals.length; i++) {
            out.push(<PitchClass>wrap12(<i32>Math.round(this.root.midi) + this.intervals[i]));
        }
        return out;
    }

    contains(pc: PitchClass): bool {
        let classes = this.pitchClasses();
        return classes.includes(pc);
    }

    clone(): Chord {
        let copy = new Chord(this.root, this.quality);
        copy.intervals = this.intervals.slice(0);
        copy.inversion = this.inversion;
        copy.bass = this.bass;
        return copy;
    }

    invert(inversion: i32): Chord {
        let copy = this.clone();
        copy.inversion = inversion;
        return copy;
    }

    transpose(semitones: f64): Chord {
        let copy = this.clone();
        copy.root = this.root.transpose(semitones);
        let bass = this.bass;
        if (bass != null) {
            copy.bass = bass.transpose(semitones);
        }
        return copy;
    }

    inOctave(octave: i32): Chord {
        let shift = <f64>((octave - this.root.octave) * 12);
        return this.transpose(shift);
    }

    withBass(bass: Note): Chord {
        let copy = this.clone();
        copy.bass = bass;
        return copy;
    }

    // Adds an extension above the root ("add" a 9th: withInterval(14)).
    withInterval(semitones: i32): Chord {
        let intervals = this.intervals.slice(0);
        if (!intervals.includes(semitones)) intervals.push(semitones);
        let copy = Chord.fromIntervals(this.root, intervals);
        copy.inversion = this.inversion;
        copy.bass = this.bass;
        return copy;
    }

    // Open voicing: every other note up an octave, so a close triad C E G
    // becomes C G E'.
    spread(): Array<Note> {
        let close = this.notes();
        let out = new Array<Note>();
        let evens = new Array<Note>();
        let odds = new Array<Note>();
        for (let i = 0; i < close.length; i++) {
            if (i % 2 == 0) evens.push(close[i]);
            else odds.push(close[i].octaveUp());
        }
        for (let i = 0; i < evens.length; i++) out.push(evens[i]);
        for (let i = 0; i < odds.length; i++) out.push(odds[i]);
        return out;
    }

    // Drop-2: the second note from the top drops an octave.
    drop2(): Array<Note> {
        let close = this.notes();
        if (close.length < 4) return close;
        let index = close.length - 2;
        let out = new Array<Note>();
        out.push(close[index].octaveDown());
        for (let i = 0; i < close.length; i++) {
            if (i != index) out.push(close[i]);
        }
        return out;
    }

    toString(): string {
        return this.name;
    }
}

// Shorthand: `chord("Am7")`.
export function chord(symbol: string, octave: i32 = 4): Chord {
    return Chord.parse(symbol, octave);
}

// Parses a space separated list of chord symbols: "C G Am F".
export function chords(symbols: string, octave: i32 = 4): Array<Chord> {
    let out = new Array<Chord>();
    let parts = symbols.split(" ");
    for (let i = 0; i < parts.length; i++) {
        if (parts[i].length > 0) out.push(Chord.parse(parts[i], octave));
    }
    return out;
}
