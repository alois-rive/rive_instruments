// Effects for the audio lane: the channel strip inserts, the shared delay
// and reverb buses, and the master limiter.

import { Mix } from "./protocol";
import { OnePole, PanGains, Svf, clampf, sinTurn, softClip, SILENCE } from "./dsp";

// A channel strip: drive, high pass, low pass and chorus in that order,
// then width, volume and pan. Sends tap the strip after the volume.
export class Strip {
    values: StaticArray<f32> = new StaticArray<f32>(Mix.count);
    left: StaticArray<f32>;
    right: StaticArray<f32>;
    lowL: Svf = new Svf();
    lowR: Svf = new Svf();
    highL: OnePole = new OnePole();
    highR: OnePole = new OnePole();
    chorusL: StaticArray<f32> = new StaticArray<f32>(4096);
    chorusR: StaticArray<f32> = new StaticArray<f32>(4096);
    chorusWrite: i32 = 0;
    chorusPhase: f32 = 0;
    pan: PanGains = new PanGains();
    sampleRate: f32 = 48000;
    dirty: bool = true;
    // Frames of tail left to process after the last voice ended.
    tail: i32 = 0;
    level: f32 = 0;

    constructor(maxFrames: i32, sampleRate: f32) {
        this.left = new StaticArray<f32>(maxFrames);
        this.right = new StaticArray<f32>(maxFrames);
        this.sampleRate = sampleRate;
        this.values[Mix.volume] = 0.8;
        this.values[Mix.pan] = 0;
        this.values[Mix.reverb] = 0.15;
        this.values[Mix.delay] = 0;
        this.values[Mix.mute] = 0;
        this.values[Mix.drive] = 0;
        this.values[Mix.lowpass] = 20000;
        this.values[Mix.highpass] = 20;
        this.values[Mix.chorus] = 0;
        this.values[Mix.width] = 1;
    }

    set(field: i32, value: f32): void {
        if (field < 0 || field >= Mix.count) return;
        this.values[field] = value;
        this.dirty = true;
    }

    clear(count: i32): void {
        let l = this.left;
        let r = this.right;
        for (let i = 0; i < count; i++) {
            l[i] = 0;
            r[i] = 0;
        }
    }

    prepare(): void {
        if (!this.dirty) return;
        this.dirty = false;
        let sr = this.sampleRate;
        this.lowL.set(this.values[Mix.lowpass], 0.1, sr);
        this.lowR.set(this.values[Mix.lowpass], 0.1, sr);
        this.highL.set(this.values[Mix.highpass], sr);
        this.highR.set(this.values[Mix.highpass], sr);
        this.pan.set(this.values[Mix.pan]);
    }

    // Runs the inserts over the strip's buffers and adds the result into the
    // master and the two sends.
    process(count: i32, masterL: StaticArray<f32>, masterR: StaticArray<f32>,
            reverbIn: StaticArray<f32>, delayIn: StaticArray<f32>): void {
        this.prepare();
        let sr = this.sampleRate;
        let v = this.values;
        let muted = v[Mix.mute] > 0.5;
        let volume: f32 = muted ? 0 : clampf(v[Mix.volume], 0, 2);
        let drive = clampf(v[Mix.drive], 0, 1);
        let useLow = v[Mix.lowpass] < 19000;
        let useHigh = v[Mix.highpass] > 25;
        let chorus = clampf(v[Mix.chorus], 0, 1);
        let width = clampf(v[Mix.width], 0, 2);
        let reverb = clampf(v[Mix.reverb], 0, 1);
        let delay = clampf(v[Mix.delay], 0, 1);
        let gl = this.pan.left * 1.4142 * volume;
        let gr = this.pan.right * 1.4142 * volume;
        let preGain: f32 = 1 + drive * 8;
        let postGain: f32 = 1 / (1 + drive * 2.5);
        let rate: f32 = 0.6 / sr;
        let base = sr * 0.012;
        let depth = sr * 0.004;
        let l = this.left;
        let r = this.right;
        let peak: f32 = 0;
        for (let i = 0; i < count; i++) {
            let x = l[i];
            let y = r[i];
            if (drive > 0) {
                x = softClip(x * preGain) * postGain;
                y = softClip(y * preGain) * postGain;
            }
            if (useHigh) {
                x = this.highL.highpass(x);
                y = this.highR.highpass(y);
            }
            if (useLow) {
                x = this.lowL.lowpass(x);
                y = this.lowR.lowpass(y);
            }
            if (chorus > 0) {
                let w = this.chorusWrite;
                this.chorusL[w] = x;
                this.chorusR[w] = y;
                this.chorusWrite = (w + 1) & 4095;
                this.chorusPhase += rate;
                if (this.chorusPhase >= 1) this.chorusPhase -= 1;
                let dl = base + depth * sinTurn(this.chorusPhase);
                let dr = base + depth * sinTurn(this.chorusPhase + 0.25);
                let wl = readDelay(this.chorusL, <f32>w - dl, 4095);
                let wr = readDelay(this.chorusR, <f32>w - dr, 4095);
                x = x * (1 - chorus * 0.5) + wl * chorus * 0.7;
                y = y * (1 - chorus * 0.5) + wr * chorus * 0.7;
            }
            if (width != 1) {
                let mid = (x + y) * 0.5;
                let side = (x - y) * 0.5 * width;
                x = mid + side;
                y = mid - side;
            }
            x *= gl;
            y *= gr;
            masterL[i] += x;
            masterR[i] += y;
            let mono = (x + y) * 0.5;
            reverbIn[i] += mono * reverb;
            delayIn[i] += mono * delay;
            peak = max<f32>(peak, max<f32>(abs<f32>(x), abs<f32>(y)));
        }
        this.level = peak;
    }
}

// Linear interpolated read at a fractional position of a power-of-two line.
export function readDelay(line: StaticArray<f32>, position: f32, mask: i32): f32 {
    let base = floor<f32>(position);
    let fraction = position - base;
    let i0 = (<i32>base) & mask;
    let a = line[i0];
    return a + fraction * (line[(i0 + 1) & mask] - a);
}

// Stereo delay with a tone filter in the feedback path and ping-pong.
export class StereoDelay {
    lineL: StaticArray<f32>;
    lineR: StaticArray<f32>;
    mask: i32;
    write: i32 = 0;
    time: f32 = 0.375;
    smoothTime: f32 = 0.375;
    feedback: f32 = 0.35;
    pingPong: f32 = 0.5;
    level: f32 = 0.6;
    toneL: OnePole = new OnePole();
    toneR: OnePole = new OnePole();
    sampleRate: f32;
    energy: f32 = 0;

    constructor(sampleRate: f32) {
        this.sampleRate = sampleRate;
        let size = 1;
        while (<f32>size < sampleRate * 2.2) size <<= 1;
        this.lineL = new StaticArray<f32>(size);
        this.lineR = new StaticArray<f32>(size);
        this.mask = size - 1;
        this.setTone(4500);
    }

    setTone(hz: f32): void {
        this.toneL.set(hz, this.sampleRate);
        this.toneR.set(hz, this.sampleRate);
    }

    process(input: StaticArray<f32>, count: i32, outL: StaticArray<f32>, outR: StaticArray<f32>): void {
        let sr = this.sampleRate;
        let maxDelay = <f32>(this.mask - 4);
        let fb = clampf(this.feedback, 0, 0.95);
        let cross = clampf(this.pingPong, 0, 1);
        let level = this.level;
        let peak: f32 = 0;
        for (let i = 0; i < count; i++) {
            this.smoothTime += (this.time - this.smoothTime) * 0.0005;
            let d = clampf(this.smoothTime * sr, 1, maxDelay);
            let w = this.write;
            let yl = readDelay(this.lineL, <f32>w - d, this.mask);
            let yr = readDelay(this.lineR, <f32>w - d, this.mask);
            let tl = this.toneL.lowpass(yl);
            let tr = this.toneR.lowpass(yr);
            let x = input[i];
            // Ping-pong: the input enters the left line and each line feeds
            // the other.
            let inL = x + fb * (tl * (1 - cross) + tr * cross);
            let inR = x * (1 - cross) + fb * (tr * (1 - cross) + tl * cross);
            this.lineL[w] = inL;
            this.lineR[w] = inR;
            this.write = (w + 1) & this.mask;
            outL[i] += yl * level;
            outR[i] += yr * level;
            peak = max<f32>(peak, abs<f32>(yl) + abs<f32>(yr) + abs<f32>(x));
        }
        this.energy = peak;
    }
}

// Freeverb: eight damped combs and four allpasses per side.
const COMB_TUNING: StaticArray<i32> = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617];
const ALLPASS_TUNING: StaticArray<i32> = [556, 441, 341, 225];
const STEREO_SPREAD: i32 = 23;

class Comb {
    buffer: StaticArray<f32>;
    index: i32 = 0;
    store: f32 = 0;

    constructor(size: i32) {
        this.buffer = new StaticArray<f32>(size);
    }

    tick(input: f32, feedback: f32, damp: f32): f32 {
        let out = this.buffer[this.index];
        this.store = out * (1 - damp) + this.store * damp;
        this.buffer[this.index] = input + this.store * feedback;
        this.index++;
        if (this.index >= this.buffer.length) this.index = 0;
        return out;
    }
}

class Allpass {
    buffer: StaticArray<f32>;
    index: i32 = 0;

    constructor(size: i32) {
        this.buffer = new StaticArray<f32>(size);
    }

    tick(input: f32): f32 {
        let buffered = this.buffer[this.index];
        let out = buffered - input;
        this.buffer[this.index] = input + buffered * 0.5;
        this.index++;
        if (this.index >= this.buffer.length) this.index = 0;
        return out;
    }
}

export class Reverb {
    combsL: Array<Comb> = new Array<Comb>();
    combsR: Array<Comb> = new Array<Comb>();
    allpassL: Array<Allpass> = new Array<Allpass>();
    allpassR: Array<Allpass> = new Array<Allpass>();
    size: f32 = 0.75;
    damping: f32 = 0.4;
    level: f32 = 0.7;
    width: f32 = 1;
    predelay: StaticArray<f32> = new StaticArray<f32>(4096);
    predelayWrite: i32 = 0;
    predelayFrames: i32 = 0;
    energy: f32 = 0;

    constructor(sampleRate: f32) {
        let scale = sampleRate / 44100;
        for (let i = 0; i < 8; i++) {
            this.combsL.push(new Comb(max<i32>(16, <i32>(<f32>COMB_TUNING[i] * scale))));
            this.combsR.push(new Comb(max<i32>(16, <i32>(<f32>(COMB_TUNING[i] + STEREO_SPREAD) * scale))));
        }
        for (let i = 0; i < 4; i++) {
            this.allpassL.push(new Allpass(max<i32>(8, <i32>(<f32>ALLPASS_TUNING[i] * scale))));
            this.allpassR.push(new Allpass(max<i32>(8, <i32>(<f32>(ALLPASS_TUNING[i] + STEREO_SPREAD) * scale))));
        }
        this.predelayFrames = min<i32>(4000, <i32>(0.02 * sampleRate));
    }

    process(input: StaticArray<f32>, count: i32, outL: StaticArray<f32>, outR: StaticArray<f32>): void {
        let feedback = 0.7 + clampf(this.size, 0, 1) * 0.28;
        let damp = clampf(this.damping, 0, 1) * 0.4;
        let wet1 = this.level * (this.width * 0.5 + 0.5);
        let wet2 = this.level * ((1 - this.width) * 0.5);
        let peak: f32 = 0;
        for (let i = 0; i < count; i++) {
            let w = this.predelayWrite;
            this.predelay[w] = input[i];
            this.predelayWrite = (w + 1) & 4095;
            let x = this.predelay[(w - this.predelayFrames) & 4095] * 0.015;
            let l: f32 = 0;
            let r: f32 = 0;
            for (let c = 0; c < 8; c++) {
                l += this.combsL[c].tick(x, feedback, damp);
                r += this.combsR[c].tick(x, feedback, damp);
            }
            for (let a = 0; a < 4; a++) {
                l = this.allpassL[a].tick(l);
                r = this.allpassR[a].tick(r);
            }
            outL[i] += l * wet1 + r * wet2;
            outR[i] += r * wet1 + l * wet2;
            peak = max<f32>(peak, abs<f32>(l) + abs<f32>(r) + abs<f32>(input[i]));
        }
        this.energy = peak;
    }
}

// Master limiter: instant attack, smooth release, then a soft clip.
export class Limiter {
    gain: f32 = 1;
    threshold: f32 = 0.9;
    releaseMul: f32 = 0.9995;

    constructor(sampleRate: f32) {
        this.releaseMul = Mathf.exp(-1 / (0.12 * sampleRate));
    }

    tick(peak: f32): f32 {
        let wanted: f32 = peak > this.threshold ? this.threshold / peak : 1;
        if (wanted < this.gain) {
            this.gain = wanted;
        } else {
            this.gain = wanted + (this.gain - wanted) * this.releaseMul;
        }
        return this.gain;
    }
}

export function quiet(x: f32): bool {
    return x < SILENCE;
}
