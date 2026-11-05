// The synthesis voices the engine plays. Each model is one `Voice`
// subclass; the engine keeps a fixed pool of each, made in `init`, so a note
// never allocates. A voice adds its stereo output into its channel's
// buffers.

import { Cmd, P, SubP, FmP, PluckP, OrganP, ModalP, DrumP, Body, Articulation, Piece } from "./protocol";
import {
    Env, Noise, OnePole, PanGains, Svf, SILENCE, TWO_PI, clampf, decayCoef, exp2f, frac,
    midiToHzf, oscillator, sinTurn, toIndex,
} from "./dsp";

// Samples between control updates (pitch, filter cutoff).
export const CHUNK: i32 = 16;

export abstract class Voice {
    active: bool = false;
    released: bool = false;
    channel: i32 = -1;
    noteId: i32 = 0;
    // Start order, for stealing the oldest voice.
    order: f64 = 0;
    sampleRate: f32 = 48000;
    velocity: f32 = 0.7;
    brightness: f32 = 0;
    articulation: i32 = 0;
    duration: f32 = 0;
    pan: PanGains = new PanGains();
    // Pitch state, in MIDI numbers.
    target: f32 = 60;
    current: f32 = 60;
    bend: f32 = 0;
    bendStep: f32 = 0;
    bendLeft: f32 = 0;
    vibrato: f32 = 0;
    vibratoPhase: f32 = 0;
    vibratoFade: f32 = 0;
    age: f32 = 0;
    // Last chunk's peak, for stealing the quietest voice.
    peak: f32 = 0;

    constructor(sampleRate: f32) {
        this.sampleRate = sampleRate;
    }

    // Takes the note's common fields; subclasses call it first.
    beginCommon(cmd: Cmd, params: StaticArray<f32>): void {
        this.active = true;
        this.released = false;
        this.noteId = cmd.id;
        this.velocity = clampf(cmd.b, 0, 1);
        this.brightness = clampf(cmd.g, -1, 1);
        this.articulation = toIndex(cmd.h, 0, 15);
        this.duration = cmd.i;
        this.pan.set(cmd.c);
        this.target = cmd.a;
        this.current = cmd.j > 0 ? cmd.j : cmd.a;
        this.bend = 0;
        this.bendLeft = cmd.e > 0 ? cmd.e * this.sampleRate : 0;
        this.bendStep = cmd.e > 0 ? cmd.d / this.bendLeft : 0;
        if (cmd.e <= 0) this.bend = cmd.d;
        this.vibrato = cmd.f;
        this.vibratoFade = 0;
        this.age = 0;
        this.peak = 1;
    }

    // A legato note on a mono channel: new pitch and id, envelopes kept.
    legato(cmd: Cmd, params: StaticArray<f32>): void {
        this.noteId = cmd.id;
        this.released = false;
        this.target = cmd.a;
        this.duration = cmd.i;
        this.velocity = clampf(cmd.b, 0, 1);
    }

    // Loudness gain from velocity and the patch's sensitivity.
    velocityGain(params: StaticArray<f32>): f32 {
        let sens = clampf(params[P.velocity], 0, 1);
        let v = this.velocity;
        return params[P.gain] * (1 - sens + sens * v * v);
    }

    // Advances glide, bend and vibrato by `frames` and returns the pitch to
    // play for them.
    pitchTick(params: StaticArray<f32>, frames: i32): f32 {
        let n = <f32>frames;
        let glide = params[P.glide];
        if (glide > 0.0005) {
            let g = Mathf.exp(-n / (glide * this.sampleRate));
            this.current = this.target + (this.current - this.target) * g;
        } else {
            this.current = this.target;
        }
        if (this.bendLeft > 0) {
            let step = min<f32>(n, this.bendLeft);
            this.bend += this.bendStep * step;
            this.bendLeft -= step;
        }
        this.age += n / this.sampleRate;
        let depth = params[P.vibratoDepth] + this.vibrato;
        let mod: f32 = 0;
        if (depth > 0) {
            this.vibratoFade = min<f32>(1, this.age * 3);
            this.vibratoPhase = frac(this.vibratoPhase + params[P.vibratoRate] * n / this.sampleRate);
            mod = sinTurn(this.vibratoPhase) * depth * this.vibratoFade;
        }
        return this.current + this.bend + mod;
    }

    abstract begin(cmd: Cmd, params: StaticArray<f32>): void;

    abstract noteOff(params: StaticArray<f32>): void;

    // Adds `count` frames into `left`/`right` from `offset`. `frame` is the
    // engine clock at `offset`, for LFOs every voice of a channel shares.
    abstract render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void;

    // A fast stop, for choke groups and stolen voices.
    choke(): void {
        this.active = false;
    }
}

// A float literal chosen by a condition, typed f32.
function pick(condition: bool, yes: f32, no: f32): f32 {
    return condition ? yes : no;
}

// Phase of a channel-wide LFO at an engine frame, so every voice of a channel
// swings together.
function sharedPhase(frame: f64, rate: f32, sampleRate: f32): f32 {
    let cycles = frame * <f64>rate / <f64>sampleRate;
    return <f32>(cycles - Math.floor(cycles));
}

// --- Subtractive -----------------------------------------------------------

export class SubVoice extends Voice {
    ph1: f32 = 0;
    ph2: f32 = 0;
    phUp: f32 = 0;
    phDown: f32 = 0;
    phSub: f32 = 0;
    amp: Env = new Env();
    fenv: Env = new Env();
    filterL: Svf = new Svf();
    filterR: Svf = new Svf();
    noise: Noise = new Noise();
    gain: f32 = 1;

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        let wasActive = this.active;
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        let attack = params[P.attack];
        let decay = params[P.decay];
        let sustain = params[P.sustain];
        let release = params[P.release];
        if (this.articulation == Articulation.pizzicato) {
            attack = 0.002;
            decay = 0.3;
            sustain = 0;
            release = 0.12;
        } else if (this.articulation == Articulation.swell && this.duration > 0) {
            attack = max<f32>(attack, this.duration * 0.6);
        }
        this.amp.configure(attack, decay, sustain, release, sr);
        this.fenv.configure(params[SubP.fAttack], params[SubP.fDecay], params[SubP.fSustain], params[SubP.fRelease], sr);
        if (!wasActive) {
            this.amp.level = 0;
            this.fenv.level = 0;
            this.ph1 = 0;
            this.ph2 = 0.37;
            this.phUp = 0.61;
            this.phDown = 0.13;
            this.phSub = 0;
            this.filterL.reset();
            this.filterR.reset();
        }
        this.noise.seed(<u32>(cmd.id * 7919 + 17));
        this.amp.start();
        this.fenv.start();
        this.gain = this.velocityGain(params);
    }

    override noteOff(params: StaticArray<f32>): void {
        this.released = true;
        this.amp.release();
        this.fenv.release();
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let sr = this.sampleRate;
        let w1 = toIndex(params[SubP.wave1], 0, 3);
        let w2 = toIndex(params[SubP.wave2], 0, 3);
        let mix2 = clampf(params[SubP.mix2], 0, 1);
        let mix1 = 1 - mix2;
        let pw = clampf(params[SubP.pulseWidth], 0.05, 0.95);
        let subLevel = params[SubP.sub];
        let noiseLevel = params[SubP.noise];
        let breath = params[SubP.breath];
        let spread = params[SubP.unison];
        let unison = spread > 0.01;
        let ratio2 = exp2f((params[SubP.semi2] + params[SubP.detune2] * 0.01) / 12);
        let up = exp2f(spread / 1200);
        let down = 1 / up;
        let resonance = params[SubP.resonance];
        let envAmount = params[SubP.envAmount];
        let keyTrack = params[SubP.keyTrack];
        let velCut = params[SubP.velToCutoff] * (this.velocity - 0.5) * 2;
        let gl = this.pan.left * this.gain;
        let gr = this.pan.right * this.gain;
        let peak: f32 = 0;
        let i = 0;
        while (i < count) {
            let n = min<i32>(CHUNK, count - i);
            let midi = this.pitchTick(params, n);
            let hz = midiToHzf(midi);
            let dt1 = clampf(hz / sr, 0, 0.45);
            let dt2 = clampf(dt1 * ratio2, 0, 0.45);
            let dtUp = clampf(dt1 * up, 0, 0.45);
            let dtDown = dt1 * down;
            let octaves = envAmount * this.fenv.level + keyTrack * (midi - 60) / 12 + this.brightness * 1.5 + velCut;
            let cutoff = params[SubP.cutoff] * exp2f(clampf(octaves, -10, 10));
            this.filterL.set(cutoff, resonance, sr);
            if (unison) this.filterR.set(cutoff, resonance, sr);
            for (let j = 0; j < n; j++) {
                let o1 = oscillator(w1, this.ph1, dt1, pw);
                let o2 = oscillator(w2, this.ph2, dt2, pw);
                let a = this.amp.next();
                this.fenv.next();
                let base = o1 * mix1 + o2 * mix2 + sinTurn(this.phSub) * subLevel;
                if (noiseLevel > 0 || breath > 0) {
                    base += this.noise.next() * (noiseLevel + breath * a);
                }
                let sl: f32;
                let srt: f32;
                if (unison) {
                    let oUp = oscillator(w1, this.phUp, dtUp, pw);
                    let oDown = oscillator(w1, this.phDown, dtDown, pw);
                    sl = this.filterL.lowpass((base + oUp * mix1 * 0.8) * 0.7);
                    srt = this.filterR.lowpass((base + oDown * mix1 * 0.8) * 0.7);
                    this.phUp += dtUp;
                    if (this.phUp >= 1) this.phUp -= 1;
                    this.phDown += dtDown;
                    if (this.phDown >= 1) this.phDown -= 1;
                } else {
                    sl = this.filterL.lowpass(base);
                    srt = sl;
                }
                let k = offset + i + j;
                let vl = sl * a * gl;
                let vr = srt * a * gr;
                left[k] += vl;
                right[k] += vr;
                peak = max<f32>(peak, abs<f32>(vl) + abs<f32>(vr));
                this.ph1 += dt1;
                if (this.ph1 >= 1) this.ph1 -= 1;
                this.ph2 += dt2;
                if (this.ph2 >= 1) this.ph2 -= 1;
                this.phSub += dt1 * 0.5;
                if (this.phSub >= 1) this.phSub -= 1;
            }
            i += n;
            if (!this.amp.active) {
                this.active = false;
                break;
            }
        }
        this.peak = peak;
    }
}

// --- FM ----------------------------------------------------------------------

const INV_TWO_PI: f32 = 0.15915494;

export class FmVoice extends Voice {
    phCarrier: f32 = 0;
    phCarrier2: f32 = 0;
    phMod1: f32 = 0;
    phMod2: f32 = 0;
    feedbackPrev: f32 = 0;
    amp: Env = new Env();
    index1: f32 = 0;
    index1Sustain: f32 = 0;
    decay1: f32 = 1;
    decay1Mul: f32 = 1;
    index2: f32 = 0;
    decay2: f32 = 1;
    decay2Mul: f32 = 1;
    gain: f32 = 1;

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        let decay = params[P.decay];
        let sustain = params[P.sustain];
        if (this.articulation == Articulation.pizzicato) {
            decay = min<f32>(decay, 0.35);
            sustain = 0;
        }
        this.amp.configure(params[P.attack], decay, sustain, params[P.release], sr);
        this.amp.level = 0;
        this.amp.start();
        let velIndex = 1 + params[FmP.velToIndex] * (this.velocity - 0.6) * 2;
        let bright = exp2f(this.brightness);
        this.index1 = max<f32>(0, params[FmP.index] * velIndex * bright);
        this.index1Sustain = clampf(params[FmP.indexSustain], 0, 1);
        this.decay1 = 1;
        this.decay1Mul = decayCoef(params[FmP.indexDecay], sr);
        this.index2 = max<f32>(0, params[FmP.index2] * velIndex * bright);
        this.decay2 = 1;
        this.decay2Mul = decayCoef(params[FmP.index2Decay], sr);
        this.phCarrier = 0;
        this.phCarrier2 = 0.25;
        this.phMod1 = 0;
        this.phMod2 = 0;
        this.feedbackPrev = 0;
        this.gain = this.velocityGain(params);
    }

    override noteOff(params: StaticArray<f32>): void {
        this.released = true;
        this.amp.release();
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let sr = this.sampleRate;
        let ratio1 = params[FmP.ratio];
        let ratio2 = params[FmP.ratio2];
        let feedback = params[FmP.feedback];
        let detune = params[FmP.detune];
        let doubled = detune != 0;
        let detuneRatio = exp2f(detune / 1200);
        let tremRate = params[FmP.tremoloRate];
        let tremDepth = clampf(params[FmP.tremoloDepth], 0, 1);
        let peak: f32 = 0;
        let i = 0;
        while (i < count) {
            let n = min<i32>(CHUNK, count - i);
            let midi = this.pitchTick(params, n);
            let dt = clampf(midiToHzf(midi) / sr, 0, 0.45);
            let dtM1 = clampf(dt * ratio1, 0, 0.49);
            let dtM2 = clampf(dt * ratio2, 0, 0.49);
            let dt2 = dt * detuneRatio;
            let gl = this.pan.left * this.gain;
            let gr = this.pan.right * this.gain;
            if (tremDepth > 0) {
                let t = sinTurn(sharedPhase(frame + <f64>i, tremRate, sr));
                gl *= 1 - tremDepth * (0.5 + 0.5 * t);
                gr *= 1 - tremDepth * (0.5 - 0.5 * t);
            }
            let s1 = this.index1Sustain;
            for (let j = 0; j < n; j++) {
                let m1 = sinTurn(this.phMod1 + feedback * this.feedbackPrev);
                this.feedbackPrev = m1;
                let m2 = sinTurn(this.phMod2);
                let modulation = (this.index1 * (s1 + (1 - s1) * this.decay1) * m1 + this.index2 * this.decay2 * m2) * INV_TWO_PI;
                let c = sinTurn(this.phCarrier + modulation);
                if (doubled) {
                    c = (c + sinTurn(this.phCarrier2 + modulation)) * 0.5;
                    this.phCarrier2 += dt2;
                    if (this.phCarrier2 >= 1) this.phCarrier2 -= 1;
                }
                let a = this.amp.next();
                let k = offset + i + j;
                let vl = c * a * gl;
                let vr = c * a * gr;
                left[k] += vl;
                right[k] += vr;
                peak = max<f32>(peak, abs<f32>(vl) + abs<f32>(vr));
                this.decay1 *= this.decay1Mul;
                this.decay2 *= this.decay2Mul;
                this.phCarrier += dt;
                if (this.phCarrier >= 1) this.phCarrier -= 1;
                this.phMod1 += dtM1;
                if (this.phMod1 >= 1) this.phMod1 -= 1;
                this.phMod2 += dtM2;
                if (this.phMod2 >= 1) this.phMod2 -= 1;
            }
            i += n;
            if (!this.amp.active) {
                this.active = false;
                break;
            }
        }
        this.peak = peak;
    }
}

// --- Plucked string (Karplus-Strong) ---------------------------------------

const PLUCK_SIZE: i32 = 8192;
const PLUCK_MASK: i32 = PLUCK_SIZE - 1;

export class PluckVoice extends Voice {
    buffer: StaticArray<f32> = new StaticArray<f32>(PLUCK_SIZE);
    write: i32 = 0;
    period: f32 = 100;
    loopGain: f32 = 0.99;
    damp: f32 = 0.5;
    lp: f32 = 0;
    dcIn: f32 = 0;
    dcOut: f32 = 0;
    noise: Noise = new Noise();
    body: OnePole = new OnePole();
    gain: f32 = 1;
    hz: f32 = 220;
    quiet: i32 = 0;

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        let hz = max<f32>(midiToHzf(this.current), sr / <f32>(PLUCK_SIZE - 8));
        this.hz = hz;
        let bright = clampf(params[PluckP.brightness] + this.brightness * 0.35 + (this.velocity - 0.7) * 0.3, 0.02, 1);
        this.damp = 0.2 + 0.79 * bright;
        let n = sr / hz;
        this.period = max<f32>(2, n - (1 - this.damp) / this.damp);
        let mute = clampf(params[PluckP.mute], 0, 1);
        let pitchFactor = clampf(exp2f(-(this.current - 52) / 30), 0.35, 2.5);
        let sustainTime = max<f32>(0.02, params[PluckP.sustainTime] * (1 - 0.92 * mute) * pitchFactor);
        if (this.articulation == Articulation.pizzicato) sustainTime = min<f32>(sustainTime, 0.25);
        this.loopGain = Mathf.pow(10, -3 / (sustainTime * hz));
        // Excitation: low-passed noise, combed at the pick position.
        this.noise.seed(<u32>cmd.id * 2654435761 + 11);
        let length = toIndex(n + 2, 2, PLUCK_SIZE - 4);
        let colour = 0.08 + 0.9 * bright * bright;
        let smooth: f32 = 0;
        let start = this.write - length;
        let level = 0.5 + 0.5 * this.velocity;
        for (let k = 0; k < length; k++) {
            smooth += colour * (this.noise.next() - smooth);
            this.buffer[(start + k) & PLUCK_MASK] = smooth * level;
        }
        let pick = toIndex(clampf(params[PluckP.pickPosition], 0.02, 0.5) * n, 1, length - 1);
        for (let k = length - 1; k >= pick; k--) {
            let at = (start + k) & PLUCK_MASK;
            this.buffer[at] = this.buffer[at] - this.buffer[(start + k - pick) & PLUCK_MASK];
        }
        this.lp = 0;
        this.dcIn = 0;
        this.dcOut = 0;
        this.body.set(clampf(params[PluckP.body], 200, 18000), sr);
        this.body.y = 0;
        this.gain = this.velocityGain(params) * 1.6;
        this.quiet = 0;
    }

    override noteOff(params: StaticArray<f32>): void {
        if (this.released) return;
        this.released = true;
        let release = max<f32>(0.02, params[P.release]);
        let releaseGain = Mathf.pow(10, -3 / (release * this.hz));
        this.loopGain = min<f32>(this.loopGain, releaseGain);
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let gl = this.pan.left * this.gain;
        let gr = this.pan.right * this.gain;
        let buffer = this.buffer;
        let period = this.period;
        let damp = this.damp;
        let loopGain = this.loopGain;
        let peak: f32 = 0;
        for (let j = 0; j < count; j++) {
            let position = <f32>this.write - period;
            let base = floor<f32>(position);
            let fraction = position - base;
            let i0 = (<i32>base) & PLUCK_MASK;
            let y0 = buffer[i0];
            let y = y0 + fraction * (buffer[(i0 + 1) & PLUCK_MASK] - y0);
            this.lp += damp * (y - this.lp);
            let v = this.lp * loopGain;
            buffer[this.write] = v;
            this.write = (this.write + 1) & PLUCK_MASK;
            // DC blocker, then the body's tone.
            let dc = v - this.dcIn + 0.995 * this.dcOut;
            this.dcIn = v;
            this.dcOut = dc;
            let s = this.body.lowpass(dc);
            let k = offset + j;
            left[k] += s * gl;
            right[k] += s * gr;
            peak = max<f32>(peak, abs<f32>(s));
        }
        this.peak = peak * this.gain;
        if (peak < SILENCE * 0.5) {
            this.quiet += count;
            if (this.quiet > <i32>(this.sampleRate * 0.05)) this.active = false;
        } else {
            this.quiet = 0;
        }
    }
}

// --- Organ -------------------------------------------------------------------

const DRAWBAR_RATIOS: StaticArray<f32> = [0.5, 1.5, 1, 2, 3, 4, 5, 6, 8];

export class OrganVoice extends Voice {
    phases: StaticArray<f32> = new StaticArray<f32>(9);
    levels: StaticArray<f32> = new StaticArray<f32>(9);
    amp: Env = new Env();
    percussion: f32 = 0;
    percussionMul: f32 = 0.999;
    percussionPhase: f32 = 0;
    click: f32 = 0;
    clickMul: f32 = 0.9;
    noise: Noise = new Noise();
    gain: f32 = 1;

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        this.amp.configure(params[P.attack], 1, 1, params[P.release], sr);
        this.amp.level = 0;
        this.amp.start();
        for (let k = 0; k < 9; k++) {
            this.phases[k] = <f32>k * 0.13;
        }
        this.percussionPhase = 0;
        this.percussion = clampf(params[OrganP.percussion], 0, 1);
        this.percussionMul = decayCoef(params[OrganP.percussionDecay], sr);
        this.click = clampf(params[OrganP.click], 0, 1) * 0.6;
        this.clickMul = decayCoef(0.012, sr);
        this.noise.seed(<u32>(cmd.id * 31 + 7));
        this.gain = this.velocityGain(params) * 0.32;
    }

    override noteOff(params: StaticArray<f32>): void {
        this.released = true;
        this.amp.release();
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let sr = this.sampleRate;
        let nyquist: f32 = 0.45;
        let harmonic = params[OrganP.percussionHarmonic] >= 2.5 ? 3 : 2;
        let rotaryRate = params[OrganP.rotaryRate];
        let rotaryDepth = clampf(params[OrganP.rotaryDepth], 0, 1);
        let peak: f32 = 0;
        let i = 0;
        while (i < count) {
            let n = min<i32>(CHUNK, count - i);
            let midi = this.pitchTick(params, n);
            let dt = midiToHzf(midi) / sr;
            for (let k = 0; k < 9; k++) {
                let bar = clampf(params[OrganP.drawbar + k], 0, 8);
                let level: f32 = bar <= 0 ? 0 : Mathf.pow(10, (bar - 8) * 0.15);
                this.levels[k] = dt * DRAWBAR_RATIOS[k] < nyquist ? level : 0;
            }
            let gl = this.pan.left * this.gain;
            let gr = this.pan.right * this.gain;
            if (rotaryDepth > 0) {
                let t = sinTurn(sharedPhase(frame + <f64>i, rotaryRate, sr));
                gl *= 1 - rotaryDepth * (0.5 + 0.5 * t);
                gr *= 1 - rotaryDepth * (0.5 - 0.5 * t);
            }
            let dtPerc = dt * <f32>harmonic;
            for (let j = 0; j < n; j++) {
                let s: f32 = 0;
                for (let k = 0; k < 9; k++) {
                    let level = this.levels[k];
                    let ph = this.phases[k];
                    if (level > 0) s += sinTurn(ph) * level;
                    ph += dt * DRAWBAR_RATIOS[k];
                    this.phases[k] = ph >= 1 ? ph - 1 : ph;
                }
                if (this.percussion > SILENCE) {
                    s += sinTurn(this.percussionPhase) * this.percussion * 1.5;
                    this.percussion *= this.percussionMul;
                }
                this.percussionPhase += dtPerc;
                if (this.percussionPhase >= 1) this.percussionPhase -= 1;
                if (this.click > SILENCE) {
                    s += this.noise.next() * this.click;
                    this.click *= this.clickMul;
                }
                let a = this.amp.next();
                let k2 = offset + i + j;
                let vl = s * a * gl;
                let vr = s * a * gr;
                left[k2] += vl;
                right[k2] += vr;
                peak = max<f32>(peak, abs<f32>(vl) + abs<f32>(vr));
            }
            i += n;
            if (!this.amp.active) {
                this.active = false;
                break;
            }
        }
        this.peak = peak;
    }
}

// --- Modal (piano, mallets, bells) -----------------------------------------

const MAX_MODES: i32 = 16;

const BODY_RATIOS: StaticArray<StaticArray<f32>> = [
    [1],
    [1, 3.98, 9.9],
    [1, 3.98, 9.98, 17.3],
    [1, 2.756, 5.404, 8.933],
    [0.5, 1, 1.183, 1.506, 2, 2.514, 2.662, 3.011, 4.166],
    [1, 5.93, 12.1],
    [1, 2, 3, 4.02, 5.1],
];
const BODY_AMPS: StaticArray<StaticArray<f32>> = [
    [1],
    [1, 0.14, 0.05],
    [1, 0.22, 0.07, 0.03],
    [1, 0.42, 0.22, 0.1],
    [0.45, 0.85, 0.6, 0.4, 0.8, 0.35, 0.3, 0.25, 0.2],
    [1, 0.2, 0.06],
    [1, 0.55, 0.35, 0.15, 0.08],
];
const BODY_DECAYS: StaticArray<StaticArray<f32>> = [
    [1],
    [1, 0.28, 0.12],
    [1, 0.35, 0.16, 0.08],
    [1, 0.6, 0.4, 0.3],
    [1, 0.8, 0.7, 0.55, 0.5, 0.35, 0.3, 0.25, 0.18],
    [1, 0.2, 0.1],
    [1, 0.7, 0.5, 0.35, 0.25],
];

export class ModalVoice extends Voice {
    re: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    im: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    cosine: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    sine: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    theta: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    damping: StaticArray<f32> = new StaticArray<f32>(MAX_MODES);
    modes: i32 = 0;
    noise: Noise = new Noise();
    strike: Svf = new Svf();
    strikeLevel: f32 = 0;
    strikeMul: f32 = 0.99;
    gain: f32 = 1;
    width: f32 = 0;

    setMode(k: i32, ratio: f32, amplitude: f32, seconds: f32, hz: f32): void {
        let sr = this.sampleRate;
        let f = hz * ratio;
        if (f > sr * 0.45 || k >= MAX_MODES) return;
        let theta = TWO_PI * f / sr;
        let d = decayCoef(seconds, sr);
        this.theta[k] = theta;
        this.damping[k] = d;
        this.cosine[k] = d * Mathf.cos(theta);
        this.sine[k] = d * Mathf.sin(theta);
        this.re[k] = amplitude;
        this.im[k] = 0;
        this.modes = k + 1;
    }

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        let midi = this.current;
        let hz = midiToHzf(midi);
        let body = toIndex(params[ModalP.body], 0, Body.count - 1);
        let decay = max<f32>(0.05, params[ModalP.decayTime]);
        let tilt = clampf(params[ModalP.damping], 0, 4);
        let hardness = clampf(params[ModalP.hardness] + this.brightness * 0.4 + (this.velocity - 0.6) * 0.6, 0, 1);
        let pitchFactor = clampf(exp2f(-(midi - 60) / 20), 0.15, 3);
        this.modes = 0;
        for (let k = 0; k < MAX_MODES; k++) {
            this.re[k] = 0;
            this.im[k] = 0;
            this.cosine[k] = 0;
            this.sine[k] = 0;
        }
        if (body == Body.piano) {
            // Two detuned strings per partial, slightly inharmonic, the
            // hammer's position notching the seventh.
            let b = clampf(params[ModalP.inharmonicity], 0, 10) * 0.00012 * exp2f((midi - 60) / 18);
            let cents = params[ModalP.detune];
            let spread = exp2f(cents / 1200);
            let partials = 8;
            let k = 0;
            for (let p = 1; p <= partials; p++) {
                let fp = <f32>p;
                let ratio = fp * Mathf.sqrt(1 + b * fp * fp);
                let position = abs<f32>(sinTurn(fp / 7 * 0.5)) / 0.4338837;
                let amplitude = Mathf.pow(1 / fp, 1.5 - 1.05 * hardness) * (0.35 + 0.65 * position);
                let seconds = decay * pitchFactor / (1 + tilt * (fp - 1) * 0.45);
                this.setMode(k, ratio * spread, amplitude * 0.5, seconds, hz);
                k = this.modes;
                this.setMode(k, ratio / spread, amplitude * 0.5, seconds * 1.15, hz);
                k = this.modes;
            }
        } else {
            let ratios = BODY_RATIOS[body];
            let amps = BODY_AMPS[body];
            let decays = BODY_DECAYS[body];
            let k = 0;
            for (let p = 0; p < ratios.length; p++) {
                let lift: f32 = p == 0 ? 1 : (0.6 + hardness * 0.9);
                let seconds = decay * decays[p] * (p == 0 ? pitchFactor : 1) / (1 + tilt * <f32>p * 0.3);
                this.setMode(k, ratios[p], amps[p] * lift, seconds, hz);
                k = this.modes;
            }
        }
        // The strike: a short burst of band-passed noise.
        this.noise.seed(<u32>(cmd.id * 48271 + 3));
        this.strike.reset();
        this.strike.set(clampf(hz * (2 + 6 * hardness), 400, 9000), 0.3, sr);
        this.strikeLevel = pick(body == Body.piano, 0.25, 0.4) * hardness;
        this.strikeMul = decayCoef(body == Body.piano ? 0.03 : 0.015, sr);
        let bodyGain: f32 = body == Body.bell ? 0.35 : 0.6;
        this.gain = this.velocityGain(params) * bodyGain;
    }

    override noteOff(params: StaticArray<f32>): void {
        if (this.released) return;
        this.released = true;
        if (params[ModalP.pedal] > 0.5) return;
        let release = max<f32>(0.02, params[P.release]);
        let d = decayCoef(release, this.sampleRate);
        for (let k = 0; k < this.modes; k++) {
            if (this.damping[k] > d) {
                this.damping[k] = d;
                this.cosine[k] = d * Mathf.cos(this.theta[k]);
                this.sine[k] = d * Mathf.sin(this.theta[k]);
            }
        }
    }

    // The pedal lifted with this voice still ringing.
    damp(params: StaticArray<f32>): void {
        let held = this.released;
        this.released = false;
        if (held) this.noteOff(params);
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let sr = this.sampleRate;
        let tremRate = params[ModalP.tremoloRate];
        let tremDepth = clampf(params[ModalP.tremoloDepth], 0, 1);
        let modes = this.modes;
        let peak: f32 = 0;
        let i = 0;
        while (i < count) {
            let n = min<i32>(CHUNK, count - i);
            this.pitchTick(params, n);
            let gl = this.pan.left * this.gain;
            let gr = this.pan.right * this.gain;
            if (tremDepth > 0) {
                let t = sinTurn(sharedPhase(frame + <f64>i, tremRate, sr));
                let g = 1 - tremDepth * (0.5 + 0.5 * t);
                gl *= g;
                gr *= g;
            }
            for (let j = 0; j < n; j++) {
                let s: f32 = 0;
                for (let k = 0; k < modes; k++) {
                    let re = this.re[k];
                    let im = this.im[k];
                    let c = this.cosine[k];
                    let sn = this.sine[k];
                    this.re[k] = re * c - im * sn;
                    let next = re * sn + im * c;
                    this.im[k] = next;
                    s += next;
                }
                if (this.strikeLevel > SILENCE) {
                    s += this.strike.bandpass(this.noise.next()) * this.strikeLevel;
                    this.strikeLevel *= this.strikeMul;
                }
                let k2 = offset + i + j;
                left[k2] += s * gl;
                right[k2] += s * gr;
            }
            i += n;
            let energy: f32 = 0;
            for (let k = 0; k < modes; k++) {
                energy += abs<f32>(this.re[k]) + abs<f32>(this.im[k]);
            }
            peak = max<f32>(peak, energy * this.gain);
            if (energy * this.gain < SILENCE && this.strikeLevel <= SILENCE) {
                this.active = false;
                break;
            }
        }
        this.peak = peak;
    }
}

// --- Drums -------------------------------------------------------------------


const METAL_HZ: StaticArray<f32> = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0];

export class DrumVoice extends Voice {
    piece: i32 = 0;
    noise: Noise = new Noise();
    // Pitched body.
    tonePhase: f32 = 0;
    toneHigh: f32 = 100;
    toneLow: f32 = 50;
    pitchEnv: f32 = 0;
    pitchMul: f32 = 0.99;
    toneLevel: f32 = 0;
    toneMul: f32 = 0.99;
    tone2Phase: f32 = 0;
    tone2Hz: f32 = 0;
    tone2Level: f32 = 0;
    tone2Mul: f32 = 0.99;
    // Noise.
    noiseLevel: f32 = 0;
    noisePeak: f32 = 0;
    noiseMul: f32 = 0.99;
    noiseRise: f32 = 0;
    noiseRiseStep: f32 = 1;
    noiseMode: i32 = 0; // 0 low, 1 band, 2 high
    noiseFilter: Svf = new Svf();
    bursts: i32 = 0;
    burstEvery: i32 = 0;
    burstClock: i32 = 0;
    // Metal: six square waves, band passed.
    metalPhases: StaticArray<f32> = new StaticArray<f32>(6);
    metalSteps: StaticArray<f32> = new StaticArray<f32>(6);
    metalCount: i32 = 0;
    metalLevel: f32 = 0;
    metalMul: f32 = 0.99;
    metalBand: Svf = new Svf();
    metalHigh: OnePole = new OnePole();
    click: f32 = 0;
    clickMul: f32 = 0.5;
    gain: f32 = 1;

    override begin(cmd: Cmd, params: StaticArray<f32>): void {
        this.beginCommon(cmd, params);
        let sr = this.sampleRate;
        let piece = toIndex(cmd.h, 0, Piece.count - 1);
        this.piece = piece;
        let tune = exp2f(params[DrumP.tune] / 12 + (cmd.a - 60) / 12);
        let ds = max<f32>(0.1, params[DrumP.decayScale]);
        let tone = clampf(params[DrumP.tone] + this.brightness * 0.4, 0, 1);
        let punch = clampf(params[DrumP.punch], 0, 1);
        let snappy = clampf(params[DrumP.snappy], 0, 1);
        let boom = clampf(params[DrumP.boom], 0, 1);
        this.noise.seed(<u32>(cmd.id * 69069 + 1));
        this.toneLevel = 0;
        this.tone2Level = 0;
        this.noiseLevel = 0;
        this.noisePeak = 0;
        this.noiseRise = 1;
        this.noiseRiseStep = 1;
        this.metalLevel = 0;
        this.metalCount = 0;
        this.click = 0;
        this.bursts = 0;
        this.tonePhase = 0;
        this.tone2Phase = 0;
        this.pitchEnv = 1;
        this.pitchMul = decayCoef(0.05, sr);
        this.noiseFilter.reset();
        if (piece == Piece.kick) {
            this.toneHigh = 150 * tune * (1 + punch);
            this.toneLow = 46 * tune;
            this.pitchMul = decayCoef(0.09 + 0.1 * boom, sr);
            this.toneLevel = 1.1;
            this.toneMul = decayCoef((0.45 + 1.6 * boom) * ds, sr);
            this.click = 0.5 * punch + 0.1;
            this.clickMul = decayCoef(0.006, sr);
            this.noiseMode = 0;
            this.noiseFilter.set(3000, 0, sr);
        } else if (piece == Piece.snare) {
            this.toneHigh = 260 * tune;
            this.toneLow = 185 * tune;
            this.pitchMul = decayCoef(0.03, sr);
            this.toneLevel = 0.55;
            this.toneMul = decayCoef(0.16 * ds, sr);
            this.tone2Hz = 330 * tune;
            this.tone2Level = 0.3;
            this.tone2Mul = decayCoef(0.1 * ds, sr);
            this.noiseLevel = 0.25 + 0.6 * snappy;
            this.noiseMul = decayCoef((0.18 + 0.2 * snappy) * ds, sr);
            this.noiseMode = 1;
            this.noiseFilter.set(2200 + 4000 * tone, 0.15, sr);
        } else if (piece == Piece.rim) {
            this.toneHigh = 500 * tune;
            this.toneLow = 470 * tune;
            this.toneLevel = 0.45;
            this.toneMul = decayCoef(0.04 * ds, sr);
            this.noiseLevel = 0.7;
            this.noiseMul = decayCoef(0.03 * ds, sr);
            this.noiseMode = 1;
            this.noiseFilter.set(1800 * tune, 0.6, sr);
            this.click = 0.5;
            this.clickMul = decayCoef(0.002, sr);
        } else if (piece == Piece.clap) {
            this.noiseLevel = 1.0;
            this.noiseMode = 1;
            this.noiseFilter.set((1000 + 800 * tone) * tune, 0.45, sr);
            this.bursts = 3;
            this.burstEvery = <i32>(0.0105 * sr);
            this.burstClock = this.burstEvery;
            this.noiseMul = decayCoef(0.012, sr);
            // The tail after the last burst uses this decay.
            this.tone2Mul = decayCoef(0.22 * ds, sr);
        } else if (piece == Piece.closedHat || piece == Piece.openHat) {
            this.setMetal(tune, 6, 1);
            this.metalLevel = 0.55;
            this.metalMul = decayCoef(pick(piece == Piece.openHat, 0.55, 0.05) * ds, sr);
            this.metalBand.set((7000 + 3000 * tone) * tune, 0.2, sr);
            this.metalHigh.set(6500, sr);
            this.noiseLevel = 0.18;
            this.noiseMul = this.metalMul;
            this.noiseMode = 2;
            this.noiseFilter.set(8000, 0.1, sr);
        } else if (piece == Piece.lowTom || piece == Piece.midTom || piece == Piece.highTom) {
            let base: f32 = piece == Piece.lowTom ? 92 : piece == Piece.midTom ? 135 : 190;
            this.toneHigh = base * 1.55 * tune;
            this.toneLow = base * tune;
            this.pitchMul = decayCoef(0.12, sr);
            this.toneLevel = 0.9;
            this.toneMul = decayCoef(0.55 * ds, sr);
            this.noiseLevel = 0.12;
            this.noiseMul = decayCoef(0.06, sr);
            this.noiseMode = 0;
            this.noiseFilter.set(2500, 0.1, sr);
        } else if (piece == Piece.crash || piece == Piece.ride) {
            let ride = piece == Piece.ride;
            this.setMetal(tune * pick(ride, 0.85, 1.1), 6, 1);
            this.metalLevel = pick(ride, 0.32, 0.45);
            this.metalMul = decayCoef(pick(ride, 2.6, 1.9) * ds, sr);
            this.metalBand.set(pick(ride, 4200, 6500) * tune, 0.1, sr);
            this.metalHigh.set(ride ? 2500 : 3500, sr);
            this.noiseLevel = ride ? 0.08 : 0.32;
            this.noiseMul = decayCoef(pick(ride, 0.8, 1.4) * ds, sr);
            this.noiseMode = 2;
            this.noiseFilter.set(5000, 0.1, sr);
            if (ride) {
                this.tone2Hz = 1280 * tune;
                this.tone2Level = 0.08 + 0.12 * tone;
                this.tone2Mul = decayCoef(0.9, sr);
            }
        } else if (piece == Piece.cowbell) {
            this.metalSteps[0] = 545 * tune / sr;
            this.metalSteps[1] = 815 * tune / sr;
            this.metalCount = 2;
            this.metalLevel = 0.6;
            this.metalMul = decayCoef(0.35 * ds, sr);
            this.metalBand.set(2600 * tune, 0.55, sr);
            this.metalHigh.set(400, sr);
        } else if (piece == Piece.shaker) {
            this.noiseLevel = 0.6;
            this.noiseRise = 0;
            this.noiseRiseStep = 1 / (0.025 * sr);
            this.noiseMul = decayCoef(0.11 * ds, sr);
            this.noiseMode = 2;
            this.noiseFilter.set(6500, 0.2, sr);
        } else if (piece == Piece.tambourine) {
            this.setMetal(tune * 1.9, 6, 1);
            this.metalLevel = 0.4;
            this.metalMul = decayCoef(0.3 * ds, sr);
            this.metalBand.set(9000, 0.3, sr);
            this.metalHigh.set(6000, sr);
            this.noiseLevel = 0.35;
            this.noiseMul = decayCoef(0.25 * ds, sr);
            this.noiseMode = 1;
            this.noiseFilter.set(9500, 0.3, sr);
        } else {
            // Clave.
            this.toneHigh = 2500 * tune;
            this.toneLow = 2480 * tune;
            this.toneLevel = 0.6;
            this.toneMul = decayCoef(0.07 * ds, sr);
        }
        this.noisePeak = this.noiseLevel;
        this.gain = this.velocityGain(params);
    }

    setMetal(tune: f32, count: i32, spread: f32): void {
        let sr = this.sampleRate;
        for (let k = 0; k < count; k++) {
            this.metalSteps[k] = METAL_HZ[k] * tune * spread / sr;
            this.metalPhases[k] = <f32>k * 0.21;
        }
        this.metalCount = count;
    }

    override noteOff(params: StaticArray<f32>): void {
        // Drums ring out; only a choke stops them.
        this.released = true;
    }

    override choke(): void {
        let fast = decayCoef(0.012, this.sampleRate);
        this.metalMul = min<f32>(this.metalMul, fast);
        this.noiseMul = min<f32>(this.noiseMul, fast);
        this.toneMul = min<f32>(this.toneMul, fast);
        this.tone2Mul = min<f32>(this.tone2Mul, fast);
    }

    override render(left: StaticArray<f32>, right: StaticArray<f32>, offset: i32, count: i32,
                    params: StaticArray<f32>, frame: f64): void {
        let sr = this.sampleRate;
        let gl = this.pan.left * this.gain;
        let gr = this.pan.right * this.gain;
        let peak: f32 = 0;
        for (let j = 0; j < count; j++) {
            let s: f32 = 0;
            if (this.toneLevel > SILENCE) {
                let hz = this.toneLow + (this.toneHigh - this.toneLow) * this.pitchEnv;
                this.pitchEnv *= this.pitchMul;
                s += sinTurn(this.tonePhase) * this.toneLevel;
                this.tonePhase = frac(this.tonePhase + hz / sr);
                this.toneLevel *= this.toneMul;
            }
            if (this.tone2Level > SILENCE) {
                s += sinTurn(this.tone2Phase) * this.tone2Level;
                this.tone2Phase = frac(this.tone2Phase + this.tone2Hz / sr);
                this.tone2Level *= this.tone2Mul;
            }
            if (this.noiseLevel > SILENCE || this.bursts > 0) {
                let x = this.noise.next();
                let filtered: f32;
                if (this.noiseMode == 0) filtered = this.noiseFilter.lowpass(x);
                else if (this.noiseMode == 1) filtered = this.noiseFilter.bandpass(x) * 2;
                else filtered = this.noiseFilter.highpass(x);
                if (this.noiseRise < 1) this.noiseRise = min<f32>(1, this.noiseRise + this.noiseRiseStep);
                s += filtered * this.noiseLevel * this.noiseRise;
                this.noiseLevel *= this.noiseMul;
                if (this.bursts > 0) {
                    this.burstClock--;
                    if (this.burstClock <= 0) {
                        this.bursts--;
                        this.noiseLevel = this.noisePeak;
                        this.burstClock = this.burstEvery;
                        if (this.bursts == 0) this.noiseMul = this.tone2Mul;
                    }
                }
            }
            if (this.metalLevel > SILENCE) {
                let m: f32 = 0;
                for (let k = 0; k < this.metalCount; k++) {
                    let ph = this.metalPhases[k] + this.metalSteps[k];
                    if (ph >= 1) ph -= 1;
                    this.metalPhases[k] = ph;
                    m += ph < 0.5 ? 1 : -1;
                }
                let band = this.metalBand.bandpass(m * 0.25);
                s += this.metalHigh.highpass(band) * this.metalLevel * 2;
                this.metalLevel *= this.metalMul;
            }
            if (this.click > SILENCE) {
                s += this.noise.next() * this.click;
                this.click *= this.clickMul;
            }
            let k2 = offset + j;
            left[k2] += s * gl;
            right[k2] += s * gr;
            peak = max<f32>(peak, abs<f32>(s));
        }
        this.peak = peak * this.gain;
        if (this.toneLevel <= SILENCE && this.tone2Level <= SILENCE && this.noiseLevel <= SILENCE &&
            this.metalLevel <= SILENCE && this.click <= SILENCE && this.bursts == 0) {
            this.active = false;
        }
    }
}
