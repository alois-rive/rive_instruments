// What instruments write: timed events into a score.
//
// An instrument's play functions never talk to the engine directly. They
// write `Event`s at the cursor of the instrument's current `Score`: the live
// score plays them right away, a song's `Track` keeps them for the
// transport. Times inside a score are in beats.

import { Note } from "../music/pitch";

export namespace EventKind {
    export const note: i32 = 0;
    export const param: i32 = 1;
}

// Per-note expression, all optional. Build one fluently:
//   fx().vibrato(0.3).bend(2, Dur.quarter).pan(-0.4)
export class Fx {
    // Extra vibrato depth in semitones (on top of the patch's).
    vibratoDepth: f64 = 0;
    // Pitch bend reached over `bendBeats` (0 bends at once).
    bendSemitones: f64 = 0;
    bendBeats: f64 = 0;
    // Pan offset, -1 (left) .. 1 (right).
    panOffset: f64 = 0;
    // Tone offset, -1 (darker) .. 1 (brighter).
    brightness: f64 = 0;
    // Start the note at this MIDI pitch and glide to it (0 for none).
    glideFrom: f64 = 0;
    // A model-specific articulation (see `Articulation`).
    articulation: i32 = 0;

    vibrato(depth: f64): Fx {
        this.vibratoDepth = depth;
        return this;
    }

    bend(semitones: f64, beats: f64 = 0): Fx {
        this.bendSemitones = semitones;
        this.bendBeats = beats;
        return this;
    }

    pan(offset: f64): Fx {
        this.panOffset = offset;
        return this;
    }

    bright(amount: f64): Fx {
        this.brightness = amount;
        return this;
    }

    slideFrom(note: Note): Fx {
        this.glideFrom = note.midi;
        return this;
    }

    articulate(code: i32): Fx {
        this.articulation = code;
        return this;
    }

    clone(): Fx {
        let copy = new Fx();
        copy.vibratoDepth = this.vibratoDepth;
        copy.bendSemitones = this.bendSemitones;
        copy.bendBeats = this.bendBeats;
        copy.panOffset = this.panOffset;
        copy.brightness = this.brightness;
        copy.glideFrom = this.glideFrom;
        copy.articulation = this.articulation;
        return copy;
    }
}

// A fresh, neutral `Fx`.
export function fx(): Fx {
    return new Fx();
}

export class Event {
    kind: i32 = EventKind.note;
    // Start, in beats from the score's origin.
    beat: f64 = 0;
    // Note length in beats.
    length: f64 = 1;
    midi: f64 = 60;
    velocity: f64 = 0.7;
    pan: f64 = 0;
    bend: f64 = 0;
    bendBeats: f64 = 0;
    vibrato: f64 = 0;
    brightness: f64 = 0;
    // Drum piece, or the articulation for pitched models.
    extra: i32 = 0;
    glideFrom: f64 = 0;
    // Held until released by id, ignoring `length` (live keys).
    hold: bool = false;
    // Parameter changes: the engine parameter and its new value.
    param: i32 = 0;
    value: f64 = 0;

    clone(): Event {
        let e = new Event();
        e.kind = this.kind;
        e.beat = this.beat;
        e.length = this.length;
        e.midi = this.midi;
        e.velocity = this.velocity;
        e.pan = this.pan;
        e.bend = this.bend;
        e.bendBeats = this.bendBeats;
        e.vibrato = this.vibrato;
        e.brightness = this.brightness;
        e.extra = this.extra;
        e.glideFrom = this.glideFrom;
        e.hold = this.hold;
        e.param = this.param;
        e.value = this.value;
        return e;
    }

    applyFx(effects: Fx?): void {
        if (effects == null) return;
        this.vibrato = effects.vibratoDepth;
        this.bend = effects.bendSemitones;
        this.bendBeats = effects.bendBeats;
        this.pan = effects.panOffset;
        this.brightness = effects.brightness;
        this.glideFrom = effects.glideFrom;
        this.extra = effects.articulation;
    }
}

// Where an instrument's events go. `cursor` is the current write position
// in beats; play functions write there and then move it on.
export abstract class Score {
    cursor: f64 = 0;

    // Called before an instrument starts a phrase: a live score moves its
    // cursor up to "now" when it has fallen behind.
    sync(): void {}

    // Writes an event (its `beat` already set) on `channel`. Returns the
    // engine note id for live notes, or -1.
    abstract write(channel: i32, event: Event): i32;

    // Lets go of a held live note.
    release(channel: i32, id: i32): void {}
}
