// The mixer: one strip per instrument, two shared effect buses (reverb and
// delay) and the master. Every setter only marks the value dirty; the
// studio sends what changed once per frame.

import { Bus, Cmd, CmdKind, EngineLink, Mix } from "../engine/protocol";
import { Tempo } from "../music/time";

export class ChannelStrip {
    channel: i32;
    name: string;
    values: StaticArray<f64> = new StaticArray<f64>(Mix.count);
    dirty: StaticArray<bool> = new StaticArray<bool>(Mix.count);
    muted: bool = false;
    soloed: bool = false;

    constructor(channel: i32, name: string) {
        this.channel = channel;
        this.name = name;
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
        this.touchAll();
    }

    touchAll(): void {
        for (let i = 0; i < Mix.count; i++) this.dirty[i] = true;
    }

    setField(field: i32, value: f64): void {
        if (this.values[field] != value) {
            this.values[field] = value;
            this.dirty[field] = true;
        }
    }

    // Linear gain, 0..2 (0.8 by default).
    get volume(): f64 { return this.values[Mix.volume]; }
    set volume(value: f64) { this.setField(Mix.volume, value); }

    // -1 (left) .. 1 (right).
    get pan(): f64 { return this.values[Mix.pan]; }
    set pan(value: f64) { this.setField(Mix.pan, value); }

    // Send levels to the shared buses, 0..1.
    get reverb(): f64 { return this.values[Mix.reverb]; }
    set reverb(value: f64) { this.setField(Mix.reverb, value); }

    get delay(): f64 { return this.values[Mix.delay]; }
    set delay(value: f64) { this.setField(Mix.delay, value); }

    // Saturation, 0..1.
    get drive(): f64 { return this.values[Mix.drive]; }
    set drive(value: f64) { this.setField(Mix.drive, value); }

    // Filter corners in Hz; 20000 and 20 leave them open.
    get lowpass(): f64 { return this.values[Mix.lowpass]; }
    set lowpass(value: f64) { this.setField(Mix.lowpass, value); }

    get highpass(): f64 { return this.values[Mix.highpass]; }
    set highpass(value: f64) { this.setField(Mix.highpass, value); }

    // Chorus amount, 0..1.
    get chorus(): f64 { return this.values[Mix.chorus]; }
    set chorus(value: f64) { this.setField(Mix.chorus, value); }

    // Stereo width: 0 mono, 1 as is, 2 wide.
    get width(): f64 { return this.values[Mix.width]; }
    set width(value: f64) { this.setField(Mix.width, value); }

    get mute(): bool { return this.muted; }
    set mute(value: bool) { this.muted = value; }

    get solo(): bool { return this.soloed; }
    set solo(value: bool) { this.soloed = value; }
}

export class ReverbBus {
    size: f64 = 0.78;
    damping: f64 = 0.45;
    level: f64 = 0.8;
    width: f64 = 1;
}

export class DelayBus {
    // Seconds; `sync` sets it from a tempo.
    time: f64 = 0.375;
    feedback: f64 = 0.35;
    // Low pass in the feedback path, Hz.
    tone: f64 = 4200;
    pingPong: f64 = 0.6;
    level: f64 = 0.7;

    // Sets the delay to a note value at a tempo: sync(tempo, Dur.dotted(Dur.eighth)).
    sync(tempo: Tempo, beats: f64): void {
        this.time = tempo.seconds(beats);
    }
}

export class Master {
    volume: f64 = 0.85;
    // Peak ceiling of the limiter, 0.1..1.
    ceiling: f64 = 0.92;
}

export class Mixer {
    strips: Array<ChannelStrip> = new Array<ChannelStrip>();
    reverb: ReverbBus = new ReverbBus();
    delay: DelayBus = new DelayBus();
    master: Master = new Master();
    sentBus: StaticArray<f64> = new StaticArray<f64>(Bus.count);
    sentMute: Array<bool> = new Array<bool>();

    constructor() {
        this.forgetSent();
    }

    // Makes the next flush send every value again (after an engine restart).
    forgetSent(): void {
        for (let i = 0; i < Bus.count; i++) this.sentBus[i] = NaN;
        for (let s = 0; s < this.strips.length; s++) {
            this.strips[s].touchAll();
            this.sentMute[s] = !this.effectiveMute(this.strips[s]);
        }
    }

    // Lets go of a channel's strip (its instrument left the studio).
    removeStrip(channel: i32): void {
        for (let s = 0; s < this.strips.length; s++) {
            if (this.strips[s].channel == channel) {
                this.strips.splice(s, 1);
                this.sentMute.splice(s, 1);
                return;
            }
        }
    }

    addStrip(channel: i32, name: string): ChannelStrip {
        let strip = new ChannelStrip(channel, name);
        this.strips.push(strip);
        this.sentMute.push(true);
        return strip;
    }

    anySolo(): bool {
        for (let i = 0; i < this.strips.length; i++) {
            if (this.strips[i].soloed) return true;
        }
        return false;
    }

    effectiveMute(strip: ChannelStrip): bool {
        return strip.muted || (this.anySolo() && !strip.soloed);
    }

    flush(link: EngineLink): void {
        let solo = this.anySolo();
        for (let s = 0; s < this.strips.length; s++) {
            let strip = this.strips[s];
            let mute = strip.muted || (solo && !strip.soloed);
            if (mute != this.sentMute[s]) {
                this.sentMute[s] = mute;
                strip.values[Mix.mute] = mute ? 1 : 0;
                strip.dirty[Mix.mute] = true;
            }
            for (let f = 0; f < Mix.count; f++) {
                if (!strip.dirty[f]) continue;
                strip.dirty[f] = false;
                let cmd = new Cmd();
                cmd.kind = CmdKind.mix;
                cmd.channel = strip.channel;
                cmd.id = f;
                cmd.a = <f32>strip.values[f];
                link.commands.send(cmd);
            }
        }
        this.sendBus(link, Bus.reverbSize, this.reverb.size);
        this.sendBus(link, Bus.reverbDamping, this.reverb.damping);
        this.sendBus(link, Bus.reverbLevel, this.reverb.level);
        this.sendBus(link, Bus.reverbWidth, this.reverb.width);
        this.sendBus(link, Bus.delayTime, this.delay.time);
        this.sendBus(link, Bus.delayFeedback, this.delay.feedback);
        this.sendBus(link, Bus.delayTone, this.delay.tone);
        this.sendBus(link, Bus.delayPingPong, this.delay.pingPong);
        this.sendBus(link, Bus.delayLevel, this.delay.level);
        this.sendBus(link, Bus.masterVolume, this.master.volume);
        this.sendBus(link, Bus.limiter, this.master.ceiling);
    }

    sendBus(link: EngineLink, field: i32, value: f64): void {
        if (this.sentBus[field] == value) return;
        this.sentBus[field] = value;
        let cmd = new Cmd();
        cmd.kind = CmdKind.bus;
        cmd.id = field;
        cmd.a = <f32>value;
        link.commands.send(cmd);
    }
}
