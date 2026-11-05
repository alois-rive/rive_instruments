// What the main lane and the audio engine say to each other.
//
// The main lane sends `Cmd` records through one ring; every record carries a
// time on the engine clock in seconds (0 or anything already past means
// "now"), so notes, parameter changes and mixer moves can all be scheduled
// ahead and land on their exact sample. The engine publishes a `Status`
// snapshot after every block: its clock, meters and voice count.

import { Ring, Snapshot } from "rive/shared";

export const MAX_CHANNELS: i32 = 48;
export const MAX_PARAMS: i32 = 32;

// The synthesis models the engine runs. Every instrument is one of these
// with its own parameters.
export namespace Model {
    // Subtractive: two band-limited oscillators, sub, noise, a resonant
    // filter with its own envelope, unison and glide.
    export const sub: i32 = 0;
    // Two-modulator FM: electric pianos, bells, mallets, basses.
    export const fm: i32 = 1;
    // Karplus-Strong plucked string.
    export const pluck: i32 = 2;
    // Nine-drawbar tonewheel organ with percussion, click and rotary.
    export const organ: i32 = 3;
    // Banks of decaying partials: piano, marimba, vibraphone, bells.
    export const modal: i32 = 4;
    // Synthesized drum kit; the note's `extra` picks the piece.
    export const drum: i32 = 5;
    export const count: i32 = 6;
}

export namespace CmdKind {
    export const note: i32 = 1;
    export const noteOff: i32 = 2;
    export const param: i32 = 3;
    export const mix: i32 = 4;
    export const bus: i32 = 5;
    export const model: i32 = 6;
    export const allOff: i32 = 7;
    // Drops every scheduled command not yet played.
    export const clear: i32 = 8;
}

// One record through the ring. Field meaning depends on `kind`:
//
//   note     channel, id = note id, a = midi, b = velocity, c = pan offset,
//            d = bend (semitones), e = bend time (s), f = vibrato (semitones),
//            g = brightness (-1..1), h = extra (drum piece / articulation),
//            i = duration (s, <= 0 holds until noteOff), j = glide-from midi
//            (0 for none)
//   noteOff  channel, id = note id
//   param    channel, id = parameter index, a = value
//   mix      channel, id = Mix field, a = value
//   bus      id = Bus field, a = value
//   model    channel, id = Model
//   allOff   channel (-1 for every channel)
//   clear    -
export class Cmd {
    kind: i32 = 0;
    channel: i32 = 0;
    id: i32 = 0;
    time: f64 = 0;
    a: f32 = 0;
    b: f32 = 0;
    c: f32 = 0;
    d: f32 = 0;
    e: f32 = 0;
    f: f32 = 0;
    g: f32 = 0;
    h: f32 = 0;
    i: f32 = 0;
    j: f32 = 0;

    copyFrom(other: Cmd): void {
        this.kind = other.kind;
        this.channel = other.channel;
        this.id = other.id;
        this.time = other.time;
        this.a = other.a;
        this.b = other.b;
        this.c = other.c;
        this.d = other.d;
        this.e = other.e;
        this.f = other.f;
        this.g = other.g;
        this.h = other.h;
        this.i = other.i;
        this.j = other.j;
    }
}

export class Status {
    // Engine clock at the end of the last block, in seconds.
    time: f64 = 0;
    sampleRate: f64 = 0;
    voices: i32 = 0;
    peakLeft: f32 = 0;
    peakRight: f32 = 0;
    // Peak level of each channel strip over the last block, 0..1+.
    levels: StaticArray<f32> = new StaticArray<f32>(MAX_CHANNELS);
}

// The start argument of the engine: the two pipes between the lanes.
export class EngineLink {
    commands: Ring<Cmd> = Ring.create<Cmd>(256 * 1024);
    status: Snapshot<Status> = Snapshot.create<Status>(2048);
}

// Channel strip fields, `CmdKind.mix`.
export namespace Mix {
    export const volume: i32 = 0;
    export const pan: i32 = 1;
    export const reverb: i32 = 2;
    export const delay: i32 = 3;
    export const mute: i32 = 4;
    export const drive: i32 = 5;
    export const lowpass: i32 = 6;
    export const highpass: i32 = 7;
    export const chorus: i32 = 8;
    export const width: i32 = 9;
    export const count: i32 = 10;
}

// Shared bus and master fields, `CmdKind.bus`.
export namespace Bus {
    export const reverbSize: i32 = 0;
    export const reverbDamping: i32 = 1;
    export const reverbLevel: i32 = 2;
    export const reverbWidth: i32 = 3;
    export const delayTime: i32 = 4;
    export const delayFeedback: i32 = 5;
    export const delayTone: i32 = 6;
    export const delayPingPong: i32 = 7;
    export const delayLevel: i32 = 8;
    export const masterVolume: i32 = 9;
    export const limiter: i32 = 10;
    export const count: i32 = 11;
}

// Parameters every model reads (indices 0..9).
export namespace P {
    export const attack: i32 = 0;
    export const decay: i32 = 1;
    export const sustain: i32 = 2;
    export const release: i32 = 3;
    export const gain: i32 = 4;
    export const velocity: i32 = 5;
    export const vibratoRate: i32 = 6;
    export const vibratoDepth: i32 = 7;
    export const glide: i32 = 8;
    export const mono: i32 = 9;
}

// Subtractive model parameters.
export namespace SubP {
    export const wave1: i32 = 10;
    export const wave2: i32 = 11;
    export const detune2: i32 = 12;
    export const semi2: i32 = 13;
    export const mix2: i32 = 14;
    export const pulseWidth: i32 = 15;
    export const sub: i32 = 16;
    export const noise: i32 = 17;
    export const cutoff: i32 = 18;
    export const resonance: i32 = 19;
    export const envAmount: i32 = 20;
    export const keyTrack: i32 = 21;
    export const fAttack: i32 = 22;
    export const fDecay: i32 = 23;
    export const fSustain: i32 = 24;
    export const fRelease: i32 = 25;
    export const unison: i32 = 26;
    export const velToCutoff: i32 = 27;
    export const breath: i32 = 28;
}

export namespace Wave {
    export const sine: i32 = 0;
    export const triangle: i32 = 1;
    export const saw: i32 = 2;
    export const square: i32 = 3;
}

// FM model parameters.
export namespace FmP {
    export const ratio: i32 = 10;
    export const index: i32 = 11;
    export const indexDecay: i32 = 12;
    export const indexSustain: i32 = 13;
    export const feedback: i32 = 14;
    export const ratio2: i32 = 15;
    export const index2: i32 = 16;
    export const index2Decay: i32 = 17;
    export const tremoloRate: i32 = 18;
    export const tremoloDepth: i32 = 19;
    export const velToIndex: i32 = 20;
    export const detune: i32 = 21;
}

// Plucked string parameters.
export namespace PluckP {
    export const sustainTime: i32 = 10;
    export const brightness: i32 = 11;
    export const pickPosition: i32 = 12;
    export const body: i32 = 13;
    export const mute: i32 = 14;
}

// Organ parameters: nine drawbars, then the rest.
export namespace OrganP {
    export const drawbar: i32 = 10; // ..18
    export const percussion: i32 = 19;
    export const percussionDecay: i32 = 20;
    export const percussionHarmonic: i32 = 21;
    export const click: i32 = 22;
    export const rotaryRate: i32 = 23;
    export const rotaryDepth: i32 = 24;
}

// Modal model parameters.
export namespace ModalP {
    export const body: i32 = 10;
    export const decayTime: i32 = 11;
    export const damping: i32 = 12;
    export const brightness: i32 = 13;
    export const hardness: i32 = 14;
    export const inharmonicity: i32 = 15;
    export const tremoloRate: i32 = 16;
    export const tremoloDepth: i32 = 17;
    export const pedal: i32 = 18;
    export const detune: i32 = 19;
}

export namespace Body {
    export const piano: i32 = 0;
    export const marimba: i32 = 1;
    export const vibraphone: i32 = 2;
    export const glockenspiel: i32 = 3;
    export const bell: i32 = 4;
    export const kalimba: i32 = 5;
    export const steelPan: i32 = 6;
    export const count: i32 = 7;
}

// Drum kit parameters.
export namespace DrumP {
    export const tune: i32 = 10;
    export const decayScale: i32 = 11;
    export const tone: i32 = 12;
    export const punch: i32 = 13;
    export const snappy: i32 = 14;
    export const boom: i32 = 15;
}

// Per-note articulation codes (the note's `h` for pitched models).
export namespace Articulation {
    export const normal: i32 = 0;
    // A short plucked envelope whatever the patch's.
    export const pizzicato: i32 = 1;
    // Attack stretched over most of the note.
    export const swell: i32 = 2;
}

// Drum kit pieces (the note's `h` on the drum model).
export namespace Piece {
    export const kick: i32 = 0;
    export const snare: i32 = 1;
    export const rim: i32 = 2;
    export const clap: i32 = 3;
    export const closedHat: i32 = 4;
    export const openHat: i32 = 5;
    export const lowTom: i32 = 6;
    export const midTom: i32 = 7;
    export const highTom: i32 = 8;
    export const crash: i32 = 9;
    export const ride: i32 = 10;
    export const cowbell: i32 = 11;
    export const shaker: i32 = 12;
    export const tambourine: i32 = 13;
    export const clave: i32 = 14;
    export const count: i32 = 15;
}
