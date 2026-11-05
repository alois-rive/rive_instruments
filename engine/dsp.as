// DSP building blocks for the audio lane: cheap oscillators, envelopes,
// filters and noise. Nothing here allocates once constructed.

export const TWO_PI: f32 = 6.2831853;
export const SILENCE: f32 = 0.00008;

// A sine of a phase in turns (1 is a whole cycle), within 7.4e-7 of
// Math.sin for about a quarter of what Mathf.sin costs compiled.
export function sinTurn(turns: f32): f32 {
    let x = turns - floor<f32>(turns + 0.5);
    let a = abs<f32>(x);
    x = copysign<f32>(min<f32>(a, 0.5 - a), x);
    let x2 = x * x;
    return x * (6.28316402 + x2 * (-41.3371429 + x2 * (81.3407669 + x2 * -70.9933929)));
}

// Fractional part, for wrapping phases.
export function frac(x: f32): f32 {
    return x - floor<f32>(x);
}

// The residual that turns a naive step into a band-limited one (PolyBLEP).
export function polyBlep(t: f32, dt: f32): f32 {
    if (t < dt) {
        let x = t / dt;
        return x + x - x * x - 1;
    }
    if (t > 1 - dt) {
        let x = (t - 1) / dt;
        return x * x + x + x + 1;
    }
    return 0;
}

// One sample of a waveform at phase `ph` advancing `dt` turns per sample.
export function oscillator(wave: i32, ph: f32, dt: f32, pw: f32): f32 {
    if (wave == 0) {
        return sinTurn(ph);
    }
    if (wave == 1) {
        return 4 * abs<f32>(ph - 0.5) - 1;
    }
    if (wave == 2) {
        return 2 * ph - 1 - polyBlep(ph, dt);
    }
    let v: f32 = ph < pw ? 1 : -1;
    return v + polyBlep(ph, dt) - polyBlep(frac(ph - pw + 1), dt);
}

export function midiToHzf(midi: f32): f32 {
    return 440 * Mathf.pow(2, (midi - 69) / 12);
}

export function exp2f(x: f32): f32 {
    return Mathf.pow(2, x);
}

// Multiplier that brings a level down by 60 dB over `seconds`.
export function decayCoef(seconds: f32, sampleRate: f32): f32 {
    let s = max<f32>(seconds, 0.0005);
    return Mathf.exp(-6.9077553 / (s * sampleRate));
}

// Smooth saturation that stays within ±1.
export function softClip(x: f32): f32 {
    if (x > 3) return 1;
    if (x < -3) return -1;
    return x * (27 + x * x) / (27 + 9 * x * x);
}

export function clampf(x: f32, lo: f32, hi: f32): f32 {
    return x < lo ? lo : x > hi ? hi : x;
}

// A float to an int without trapping on NaN or range.
export function toIndex(x: f32, lo: i32, hi: i32): i32 {
    if (!(x >= <f32>lo)) return lo;
    if (x >= <f32>hi) return hi;
    return <i32>x;
}

// Deterministic white noise (xorshift32) in -1..1.
export class Noise {
    state: u32 = 0x9E3779B9;

    seed(value: u32): void {
        this.state = value == 0 ? 0x9E3779B9 : value;
    }

    next(): f32 {
        let s = this.state;
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        this.state = s;
        return <f32>(<i32>s) * 4.656613e-10;
    }
}

// ADSR envelope: linear attack, exponential decay and release. Times are
// to -60 dB; `start` keeps the current level so a retrigger does not click.
export class Env {
    stage: i32 = 0; // 0 idle, 1 attack, 2 decay, 3 sustain, 4 release
    level: f32 = 0;
    attackStep: f32 = 1;
    decayMul: f32 = 0.999;
    sustain: f32 = 1;
    releaseMul: f32 = 0.999;

    configure(attack: f32, decay: f32, sustain: f32, release: f32, sampleRate: f32): void {
        this.attackStep = 1 / (max<f32>(attack, 0.0005) * sampleRate);
        this.decayMul = decayCoef(decay, sampleRate);
        this.sustain = clampf(sustain, 0, 1);
        this.releaseMul = decayCoef(release, sampleRate);
    }

    start(): void {
        this.stage = 1;
    }

    release(): void {
        if (this.stage != 0) this.stage = 4;
    }

    get active(): bool {
        return this.stage != 0;
    }

    next(): f32 {
        let stage = this.stage;
        if (stage == 1) {
            this.level += this.attackStep;
            if (this.level >= 1) {
                this.level = 1;
                this.stage = 2;
            }
        } else if (stage == 2) {
            let s = this.sustain;
            this.level = s + (this.level - s) * this.decayMul;
            if (this.level - s < 0.0001) {
                this.level = s;
                this.stage = s < SILENCE ? 0 : 3;
            }
        } else if (stage == 4) {
            this.level *= this.releaseMul;
            if (this.level < SILENCE) {
                this.level = 0;
                this.stage = 0;
            }
        }
        return this.level;
    }
}

// Zavalishin / Simper state variable filter: low, band and high outputs.
export class Svf {
    ic1: f32 = 0;
    ic2: f32 = 0;
    a1: f32 = 1;
    a2: f32 = 0;
    a3: f32 = 0;
    k: f32 = 2;
    low: f32 = 0;
    band: f32 = 0;
    high: f32 = 0;

    // `resonance` 0..1; 1 is close to self-oscillation.
    set(cutoff: f32, resonance: f32, sampleRate: f32): void {
        let fc = clampf(cutoff, 16, sampleRate * 0.45);
        let g = Mathf.tan(3.14159265 * fc / sampleRate);
        let k = 2 - 1.96 * clampf(resonance, 0, 1);
        this.k = k;
        this.a1 = 1 / (1 + g * (g + k));
        this.a2 = g * this.a1;
        this.a3 = g * this.a2;
    }

    reset(): void {
        this.ic1 = 0;
        this.ic2 = 0;
    }

    tick(v0: f32): void {
        let v3 = v0 - this.ic2;
        let v1 = this.a1 * this.ic1 + this.a2 * v3;
        let v2 = this.ic2 + this.a2 * this.ic1 + this.a3 * v3;
        this.ic1 = 2 * v1 - this.ic1;
        this.ic2 = 2 * v2 - this.ic2;
        this.low = v2;
        this.band = v1;
        this.high = v0 - this.k * v1 - v2;
    }

    lowpass(v0: f32): f32 {
        this.tick(v0);
        return this.low;
    }

    bandpass(v0: f32): f32 {
        this.tick(v0);
        return this.band;
    }

    highpass(v0: f32): f32 {
        this.tick(v0);
        return this.high;
    }
}

// One-pole low pass; `highpass` returns the input minus the low pass.
export class OnePole {
    y: f32 = 0;
    a: f32 = 1;

    set(cutoff: f32, sampleRate: f32): void {
        let fc = clampf(cutoff, 1, sampleRate * 0.49);
        this.a = 1 - Mathf.exp(-TWO_PI * fc / sampleRate);
    }

    lowpass(x: f32): f32 {
        this.y += this.a * (x - this.y);
        return this.y;
    }

    highpass(x: f32): f32 {
        this.y += this.a * (x - this.y);
        return x - this.y;
    }
}

// Equal-power pan gains for a position in -1..1.
export class PanGains {
    left: f32 = 0.7071;
    right: f32 = 0.7071;

    set(pan: f32): void {
        let p = (clampf(pan, -1, 1) + 1) * 0.125; // 0..0.25 turns
        this.left = sinTurn(p + 0.25);
        this.right = sinTurn(p);
    }
}
