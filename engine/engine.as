// The audio engine: one processor that plays every instrument.
//
// It owns a fixed pool of voices per synthesis model, one strip per mixer
// channel, a delay and a reverb bus and the master limiter, all made in
// `init`. Commands arrive through the ring stamped with an engine time;
// they wait in a pending list and run on their exact sample, splitting the
// block where they land.

import { AudioProcessor } from "rive/audio";
import {
    Bus, Cmd, CmdKind, EngineLink, MAX_CHANNELS, MAX_PARAMS, Model, ModalP, P, Piece, Status,
} from "./protocol";
import { DrumVoice, FmVoice, ModalVoice, OrganVoice, PluckVoice, SubVoice, Voice } from "./voices";
import { Limiter, Reverb, StereoDelay, Strip } from "./effects";
import { SILENCE, clampf, softClip, toIndex } from "./dsp";

const MAX_PENDING: i32 = 4096;
// Voices per model: sub, fm, pluck, organ, modal, drum.
const POOL_SIZES: StaticArray<i32> = [32, 24, 24, 16, 40, 32];

function finite(x: f32): f32 {
    return !isNaN<f32>(x) && x < 1e9 && x > -1e9 ? x : 0;
}

export class Engine extends AudioProcessor<EngineLink> {
    link: EngineLink? = null;
    sampleRate: f32 = 48000;
    outChannels: i32 = 2;
    clock: f64 = 0;
    order: f64 = 0;
    incoming: Cmd = new Cmd();
    pending: StaticArray<Cmd> = new StaticArray<Cmd>(MAX_PENDING);
    pendingCount: i32 = 0;
    strips: Array<Strip> = new Array<Strip>();
    cleared: StaticArray<bool> = new StaticArray<bool>(MAX_CHANNELS);
    params: Array<StaticArray<f32>> = new Array<StaticArray<f32>>();
    models: StaticArray<i32> = new StaticArray<i32>(MAX_CHANNELS);
    pools: Array<Array<Voice>> = new Array<Array<Voice>>();
    masterL: StaticArray<f32> = new StaticArray<f32>(0);
    masterR: StaticArray<f32> = new StaticArray<f32>(0);
    reverbIn: StaticArray<f32> = new StaticArray<f32>(0);
    delayIn: StaticArray<f32> = new StaticArray<f32>(0);
    delay: StereoDelay = new StereoDelay(8);
    reverb: Reverb = new Reverb(8);
    limiter: Limiter = new Limiter(48000);
    masterVolume: f32 = 0.8;
    busTail: i32 = 0;
    status: Status = new Status();
    asleep: bool = false;

    override init(sampleRate: f64, maxFrames: i32, channels: i32, link: EngineLink): void {
        let sr = <f32>sampleRate;
        this.link = link;
        this.sampleRate = sr;
        this.outChannels = channels;
        for (let i = 0; i < MAX_PENDING; i++) {
            this.pending[i] = new Cmd();
        }
        for (let c = 0; c < MAX_CHANNELS; c++) {
            this.strips.push(new Strip(maxFrames, sr));
            this.params.push(new StaticArray<f32>(MAX_PARAMS));
            this.models[c] = -1;
        }
        for (let m = 0; m < Model.count; m++) {
            let pool = new Array<Voice>();
            for (let v = 0; v < POOL_SIZES[m]; v++) {
                pool.push(makeVoice(m, sr));
            }
            this.pools.push(pool);
        }
        this.masterL = new StaticArray<f32>(maxFrames);
        this.masterR = new StaticArray<f32>(maxFrames);
        this.reverbIn = new StaticArray<f32>(maxFrames);
        this.delayIn = new StaticArray<f32>(maxFrames);
        this.delay = new StereoDelay(sr);
        this.reverb = new Reverb(sr);
        this.limiter = new Limiter(sr);
        this.status.sampleRate = sampleRate;
    }

    override process(out: StaticArray<f32>, frames: i32, startFrame: f64): void {
        let link = this.link!;
        while (link.commands.receiveInto(this.incoming)) {
            this.accept(this.incoming);
        }
        let blockStart = this.clock;
        let blockEnd = blockStart + <f64>frames;
        for (let c = 0; c < MAX_CHANNELS; c++) {
            this.cleared[c] = false;
        }

        // Asleep: nothing sounding, nothing due, every tail gone.
        let busy = this.anyVoiceActive() || this.busTail > 0 || this.nextDue(blockStart, frames) < frames;
        if (!busy) {
            for (let c = 0; c < MAX_CHANNELS; c++) {
                if (this.strips[c].tail > 0) busy = true;
            }
        }
        if (!busy) {
            this.clock = blockEnd;
            if (!this.asleep) {
                this.asleep = true;
                this.publish(true);
            } else {
                this.status.time = this.clock / <f64>this.sampleRate;
                link.status.publish(this.status);
            }
            return;
        }
        this.asleep = false;

        // Voices, split where commands land.
        let position = 0;
        while (position < frames) {
            let due = this.nextDue(blockStart + <f64>position, frames - position);
            let next = position + due;
            if (next > position) {
                this.renderVoices(position, next - position, blockStart + <f64>position, frames);
                position = next;
            }
            if (position < frames) {
                this.runDue(blockStart + <f64>position);
            }
        }

        // Strips into the master and the sends.
        let ml = this.masterL;
        let mr = this.masterR;
        for (let i = 0; i < frames; i++) {
            ml[i] = 0;
            mr[i] = 0;
            this.reverbIn[i] = 0;
            this.delayIn[i] = 0;
        }
        let sendsActive = false;
        for (let c = 0; c < MAX_CHANNELS; c++) {
            let strip = this.strips[c];
            if (this.cleared[c]) {
                strip.tail = <i32>(this.sampleRate * 0.1);
            } else if (strip.tail > 0) {
                strip.clear(frames);
                strip.tail -= frames;
            } else {
                strip.level = 0;
                continue;
            }
            strip.process(frames, ml, mr, this.reverbIn, this.delayIn);
            sendsActive = true;
        }

        // Buses ring on for a while after their input stops.
        if (sendsActive) {
            this.busTail = <i32>(this.sampleRate * 12);
        }
        if (this.busTail > 0) {
            this.delay.process(this.delayIn, frames, ml, mr);
            this.reverb.process(this.reverbIn, frames, ml, mr);
            this.busTail -= frames;
            if (!sendsActive && this.delay.energy < SILENCE && this.reverb.energy < SILENCE) {
                this.busTail = 0;
            }
        }

        // Master volume and limiter, into the device's channel layout.
        let channels = this.outChannels;
        let volume = this.masterVolume;
        let peakL: f32 = 0;
        let peakR: f32 = 0;
        for (let i = 0; i < frames; i++) {
            let l = ml[i] * volume;
            let r = mr[i] * volume;
            let g = this.limiter.tick(max<f32>(abs<f32>(l), abs<f32>(r)));
            l = softClip(l * g);
            r = softClip(r * g);
            peakL = max<f32>(peakL, abs<f32>(l));
            peakR = max<f32>(peakR, abs<f32>(r));
            if (channels == 1) {
                out[i] = (l + r) * 0.5;
            } else {
                out[i * channels] = l;
                out[i * channels + 1] = r;
            }
        }
        this.clock = blockEnd;
        this.status.peakLeft = peakL;
        this.status.peakRight = peakR;
        this.publish(false);
    }

    publish(silent: bool): void {
        let status = this.status;
        status.time = this.clock / <f64>this.sampleRate;
        let voices = 0;
        for (let m = 0; m < Model.count; m++) {
            let pool = this.pools[m];
            for (let v = 0; v < pool.length; v++) {
                if (pool[v].active) voices++;
            }
        }
        status.voices = voices;
        for (let c = 0; c < MAX_CHANNELS; c++) {
            status.levels[c] = silent ? 0 : this.strips[c].level;
        }
        if (silent) {
            status.peakLeft = 0;
            status.peakRight = 0;
        }
        this.link!.status.publish(status);
    }

    anyVoiceActive(): bool {
        for (let m = 0; m < Model.count; m++) {
            let pool = this.pools[m];
            for (let v = 0; v < pool.length; v++) {
                if (pool[v].active) return true;
            }
        }
        return false;
    }

    // Frames from `from` to the first pending command, or `limit` when none
    // is due within it. Late commands are due at once.
    nextDue(from: f64, limit: i32): i32 {
        let best = <f64>limit;
        for (let i = 0; i < this.pendingCount; i++) {
            let wait = this.pending[i].time - from;
            if (wait < best) best = wait;
        }
        if (best <= 0) return 0;
        return best >= <f64>limit ? limit : <i32>Math.ceil(best);
    }

    runDue(at: f64): void {
        let i = 0;
        while (i < this.pendingCount) {
            let cmd = this.pending[i];
            if (cmd.time <= at) {
                this.execute(cmd, at);
                // Executing may have queued more; take the last into this slot.
                let last = this.pendingCount - 1;
                if (i != last) {
                    let moved = this.pending[last];
                    this.pending[last] = cmd;
                    this.pending[i] = moved;
                }
                this.pendingCount = last;
            } else {
                i++;
            }
        }
    }

    // Takes a command off the ring: control changes and anything already due
    // run now, the rest wait for their frame.
    accept(cmd: Cmd): void {
        cmd.a = finite(cmd.a);
        cmd.b = finite(cmd.b);
        cmd.c = finite(cmd.c);
        cmd.d = finite(cmd.d);
        cmd.e = finite(cmd.e);
        cmd.f = finite(cmd.f);
        cmd.g = finite(cmd.g);
        cmd.h = finite(cmd.h);
        cmd.i = finite(cmd.i);
        cmd.j = finite(cmd.j);
        if (cmd.kind == CmdKind.clear) {
            this.clearPending();
            return;
        }
        // A note released before it started (a quick tap: live notes are
        // scheduled a little ahead, their release is not) would otherwise
        // start after its note-off and hold forever. Shorten it instead.
        if (cmd.kind == CmdKind.noteOff && this.shortenPending(cmd.channel, cmd.id)) {
            return;
        }
        let frame = isNaN<f64>(cmd.time) ? 0 : cmd.time * <f64>this.sampleRate;
        if (frame <= this.clock || cmd.kind == CmdKind.model) {
            this.execute(cmd, this.clock);
            return;
        }
        this.enqueue(cmd, frame);
    }

    // Gives a pending held note a short length. Returns false when no note
    // with that id is waiting.
    shortenPending(channel: i32, id: i32): bool {
        for (let i = 0; i < this.pendingCount; i++) {
            let pending = this.pending[i];
            if (pending.kind == CmdKind.note && pending.channel == channel && pending.id == id) {
                if (pending.i <= 0 || pending.i > 0.06) pending.i = 0.06;
                return true;
            }
        }
        return false;
    }

    enqueue(cmd: Cmd, frame: f64): void {
        if (this.pendingCount >= MAX_PENDING) {
            this.execute(cmd, this.clock);
            return;
        }
        let slot = this.pending[this.pendingCount];
        slot.copyFrom(cmd);
        slot.time = frame;
        this.pendingCount++;
    }

    // Drops scheduled commands, keeping note-offs so nothing hangs.
    clearPending(): void {
        let kept = 0;
        for (let i = 0; i < this.pendingCount; i++) {
            let cmd = this.pending[i];
            if (cmd.kind == CmdKind.noteOff) {
                let slot = this.pending[kept];
                this.pending[kept] = cmd;
                this.pending[i] = slot;
                kept++;
            }
        }
        this.pendingCount = kept;
    }

    execute(cmd: Cmd, at: f64): void {
        let kind = cmd.kind;
        let channel = cmd.channel;
        if (kind == CmdKind.bus) {
            this.setBus(cmd.id, cmd.a);
            return;
        }
        if (kind == CmdKind.allOff) {
            for (let c = 0; c < MAX_CHANNELS; c++) {
                if (channel < 0 || channel == c) this.releaseChannel(c);
            }
            return;
        }
        if (channel < 0 || channel >= MAX_CHANNELS) return;
        if (kind == CmdKind.note) {
            this.noteOn(cmd, at);
        } else if (kind == CmdKind.noteOff) {
            this.noteOff(channel, cmd.id);
        } else if (kind == CmdKind.param) {
            if (cmd.id >= 0 && cmd.id < MAX_PARAMS) {
                this.params[channel][cmd.id] = cmd.a;
                if (cmd.id == ModalP.pedal && cmd.a < 0.5 && this.models[channel] == Model.modal) {
                    this.pedalUp(channel);
                }
            }
        } else if (kind == CmdKind.mix) {
            this.strips[channel].set(cmd.id, cmd.a);
        } else if (kind == CmdKind.model) {
            let model = cmd.id;
            if (model != this.models[channel]) {
                this.killChannel(channel);
                this.models[channel] = model >= 0 && model < Model.count ? model : -1;
            }
        }
    }

    noteOn(cmd: Cmd, at: f64): void {
        let channel = cmd.channel;
        let model = this.models[channel];
        if (model < 0) return;
        let params = this.params[channel];
        let pool = this.pools[model];
        if (model == Model.drum) {
            let piece = toIndex(cmd.h, 0, Piece.count - 1);
            if (piece == Piece.closedHat) this.chokeHats(channel);
        }
        let voice: Voice? = null;
        if (params[P.mono] > 0.5) {
            for (let v = 0; v < pool.length; v++) {
                let candidate = pool[v];
                if (candidate.active && candidate.channel == channel && !candidate.released) {
                    voice = candidate;
                    break;
                }
            }
            if (voice != null) {
                voice.legato(cmd, params);
            }
        }
        if (voice == null) {
            let fresh = this.allocate(pool);
            fresh.channel = channel;
            fresh.order = this.order;
            this.order += 1;
            fresh.begin(cmd, params);
            voice = fresh;
        }
        if (cmd.i > 0) {
            this.enqueueOff(channel, cmd.id, at + <f64>cmd.i * <f64>this.sampleRate);
        }
    }

    enqueueOff(channel: i32, id: i32, frame: f64): void {
        if (this.pendingCount >= MAX_PENDING) return;
        let slot = this.pending[this.pendingCount];
        slot.kind = CmdKind.noteOff;
        slot.channel = channel;
        slot.id = id;
        slot.time = frame;
        this.pendingCount++;
    }

    allocate(pool: Array<Voice>): Voice {
        let oldest: Voice = pool[0];
        let quietestReleased: Voice? = null;
        for (let v = 0; v < pool.length; v++) {
            let voice = pool[v];
            if (!voice.active) return voice;
            if (voice.released) {
                if (quietestReleased == null || voice.peak < quietestReleased.peak) quietestReleased = voice;
            }
            if (voice.order < oldest.order) oldest = voice;
        }
        if (quietestReleased != null) return quietestReleased;
        return oldest;
    }

    noteOff(channel: i32, id: i32): void {
        let model = this.models[channel];
        if (model < 0) return;
        let params = this.params[channel];
        let pool = this.pools[model];
        for (let v = 0; v < pool.length; v++) {
            let voice = pool[v];
            if (voice.active && voice.channel == channel && voice.noteId == id) {
                voice.noteOff(params);
            }
        }
    }

    releaseChannel(channel: i32): void {
        let model = this.models[channel];
        if (model < 0) return;
        let params = this.params[channel];
        let pool = this.pools[model];
        for (let v = 0; v < pool.length; v++) {
            let voice = pool[v];
            if (voice.active && voice.channel == channel) voice.noteOff(params);
        }
    }

    killChannel(channel: i32): void {
        for (let m = 0; m < Model.count; m++) {
            let pool = this.pools[m];
            for (let v = 0; v < pool.length; v++) {
                if (pool[v].channel == channel) pool[v].active = false;
            }
        }
    }

    chokeHats(channel: i32): void {
        let pool = this.pools[Model.drum];
        for (let v = 0; v < pool.length; v++) {
            let voice = pool[v];
            if (voice.active && voice.channel == channel && (<DrumVoice>voice).piece == Piece.openHat) {
                voice.choke();
            }
        }
    }

    pedalUp(channel: i32): void {
        let params = this.params[channel];
        let pool = this.pools[Model.modal];
        for (let v = 0; v < pool.length; v++) {
            let voice = pool[v];
            if (voice.active && voice.channel == channel) (<ModalVoice>voice).damp(params);
        }
    }

    renderVoices(offset: i32, count: i32, frame: f64, blockFrames: i32): void {
        for (let m = 0; m < Model.count; m++) {
            let pool = this.pools[m];
            for (let v = 0; v < pool.length; v++) {
                let voice = pool[v];
                if (!voice.active) continue;
                let channel = voice.channel;
                if (channel < 0 || channel >= MAX_CHANNELS) {
                    voice.active = false;
                    continue;
                }
                let strip = this.strips[channel];
                if (!this.cleared[channel]) {
                    strip.clear(blockFrames);
                    this.cleared[channel] = true;
                }
                voice.render(strip.left, strip.right, offset, count, this.params[channel], frame);
            }
        }
    }

    setBus(field: i32, value: f32): void {
        if (field == Bus.reverbSize) this.reverb.size = value;
        else if (field == Bus.reverbDamping) this.reverb.damping = value;
        else if (field == Bus.reverbLevel) this.reverb.level = clampf(value, 0, 2);
        else if (field == Bus.reverbWidth) this.reverb.width = clampf(value, 0, 1);
        else if (field == Bus.delayTime) this.delay.time = clampf(value, 0.01, 2);
        else if (field == Bus.delayFeedback) this.delay.feedback = value;
        else if (field == Bus.delayTone) this.delay.setTone(value);
        else if (field == Bus.delayPingPong) this.delay.pingPong = value;
        else if (field == Bus.delayLevel) this.delay.level = clampf(value, 0, 2);
        else if (field == Bus.masterVolume) this.masterVolume = clampf(value, 0, 2);
        else if (field == Bus.limiter) this.limiter.threshold = clampf(value, 0.1, 1);
    }
}

function makeVoice(model: i32, sampleRate: f32): Voice {
    if (model == Model.sub) return new SubVoice(sampleRate);
    if (model == Model.fm) return new FmVoice(sampleRate);
    if (model == Model.pluck) return new PluckVoice(sampleRate);
    if (model == Model.organ) return new OrganVoice(sampleRate);
    if (model == Model.modal) return new ModalVoice(sampleRate);
    return new DrumVoice(sampleRate);
}
