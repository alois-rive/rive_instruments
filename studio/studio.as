// The studio: the main lane's side of the audio engine.
//
//   let studio = new Studio();
//   let piano = studio.add(new GrandPiano());
//   studio.start();
//   piano.chord(chord("Cmaj7"));          // plays now
//
// Call `studio.update()` once per frame (from a script's `advance`): it
// reads the engine's clock and meters, sends parameter and mixer changes,
// and lets the transport schedule the song ahead.

import { Audio, AudioHandle } from "rive/audio";
import { Engine } from "../engine/engine";
import { Cmd, CmdKind, EngineLink, MAX_CHANNELS, Status } from "../engine/protocol";
import { Instrument } from "../instruments/instrument";
import { ChannelStrip, Mixer } from "./mixer";
import { Event, EventKind, Score } from "./score";
import { Song } from "./song";
import { Tempo } from "../music/time";

// Plays what an instrument writes as soon as possible: its cursor is pinned
// to the engine clock whenever it falls behind, so a phrase written in one
// go plays from "now" with its own timing.
export class LiveScore extends Score {
    studio: Studio;
    // Engine time of beat 0.
    origin: f64 = 0;

    constructor(studio: Studio) {
        super();
        this.studio = studio;
    }

    override sync(): void {
        let tempo = this.studio.tempo;
        let now = this.studio.now() + this.studio.latency;
        if (this.origin + tempo.seconds(this.cursor) < now) {
            this.origin = now;
            this.cursor = 0;
        }
    }

    override write(channel: i32, event: Event): i32 {
        let tempo = this.studio.tempo;
        return this.studio.schedule(channel, this.origin + tempo.seconds(event.beat), event, tempo);
    }

    override release(channel: i32, id: i32): void {
        this.studio.noteOff(channel, id, 0);
    }
}

export class Transport {
    studio: Studio;
    song: Song? = null;
    playing: bool = false;
    // Engine time of beat 0 of the current pass.
    origin: f64 = 0;
    // Beats already handed to the engine in the current pass.
    scheduled: f64 = 0;
    cursors: Array<i32> = new Array<i32>();
    // How far ahead events are sent, in seconds.
    lookahead: f64 = 0.3;
    passes: i32 = 0;

    constructor(studio: Studio) {
        this.studio = studio;
    }

    // Starts the song from its first beat, `delay` seconds from now.
    play(song: Song, delay: f64 = 0.1): void {
        this.stop();
        song.finish();
        this.song = song;
        this.origin = this.studio.now() + this.studio.latency + delay;
        this.scheduled = 0;
        this.passes = 0;
        this.cursors = new Array<i32>();
        for (let i = 0; i < song.tracks.length; i++) this.cursors.push(0);
        this.playing = true;
    }

    // Stops the song: drops what was scheduled and releases its notes.
    stop(): void {
        let song = this.song;
        if (!this.playing || song == null) return;
        this.playing = false;
        this.studio.clearScheduled();
        for (let i = 0; i < song.tracks.length; i++) {
            this.studio.allOff(song.tracks[i].instrument.channel);
        }
    }

    // Position in beats within the current pass (0 when stopped).
    get position(): f64 {
        let song = this.song;
        if (!this.playing || song == null) return 0;
        return Math.max(0, song.tempo.beats(this.studio.now() - this.origin));
    }

    // Fraction of the song played, 0..1.
    get progress(): f64 {
        let song = this.song;
        if (song == null) return 0;
        let duration = song.duration;
        return duration > 0 ? Math.min(1, this.position / duration) : 0;
    }

    update(): void {
        let song = this.song;
        if (!this.playing || song == null) return;
        let tempo = song.tempo;
        let duration = song.duration;
        let horizon = tempo.beats(this.studio.now() + this.lookahead - this.origin);
        let guard = 0;
        while (horizon > this.scheduled && guard < 8) {
            guard++;
            let until = Math.min(horizon, duration);
            for (let t = 0; t < song.tracks.length; t++) {
                let track = song.tracks[t];
                let events = track.events;
                let index = this.cursors[t];
                while (index < events.length && events[index].beat < until) {
                    let event = events[index];
                    if (event.beat >= this.scheduled) {
                        this.studio.schedule(track.instrument.channel,
                                             this.origin + tempo.seconds(event.beat), event, tempo);
                    }
                    index++;
                }
                this.cursors[t] = index;
            }
            this.scheduled = until;
            if (horizon < duration) break;
            if (!song.loop) {
                // Ends once the last notes have had time to ring.
                if (this.studio.now() > this.origin + tempo.seconds(duration) + 0.5) {
                    this.playing = false;
                }
                break;
            }
            // Wrap into the next pass.
            this.origin += tempo.seconds(duration);
            this.scheduled = 0;
            horizon -= duration;
            this.passes++;
            for (let t = 0; t < this.cursors.length; t++) this.cursors[t] = 0;
        }
    }
}

export class Studio {
    link: EngineLink = new EngineLink();
    handle: AudioHandle? = null;
    status: Status = new Status();
    mixer: Mixer = new Mixer();
    transport: Transport;
    live: Array<LiveScore> = new Array<LiveScore>();
    instruments: Array<Instrument> = new Array<Instrument>();
    used: StaticArray<bool> = new StaticArray<bool>(MAX_CHANNELS);
    // Tempo of live playing (songs carry their own).
    tempo: Tempo = new Tempo(110);
    // Seconds between asking for a live note and hearing it scheduled.
    latency: f64 = 0.04;
    nextId: i32 = 1;
    restarts: i32 = 0;
    failure: string = "";

    constructor() {
        this.transport = new Transport(this);
    }

    // Adds an instrument on the first free mixer channel and returns it.
    add<T extends Instrument>(instrument: T): T {
        let channel = -1;
        for (let c = 0; c < MAX_CHANNELS; c++) {
            if (!this.used[c]) {
                channel = c;
                break;
            }
        }
        if (channel < 0) {
            throw new Error("the studio holds at most " + MAX_CHANNELS.toString() + " instruments");
        }
        this.used[channel] = true;
        instrument.channel = channel;
        instrument.strip = this.mixer.addStrip(channel, instrument.name);
        let score = new LiveScore(this);
        this.live.push(score);
        instrument.live = score;
        instrument.score = score;
        instrument.resend();
        this.instruments.push(instrument);
        return instrument;
    }

    // Takes an instrument out of the studio: its notes are released and its
    // channel is free for the next `add`.
    remove(instrument: Instrument): void {
        let index = this.instruments.indexOf(instrument);
        if (index < 0) return;
        let channel = instrument.channel;
        this.allOff(channel);
        this.instruments.splice(index, 1);
        let live = this.live.indexOf(<LiveScore>instrument.live);
        if (live >= 0) this.live.splice(live, 1);
        this.mixer.removeStrip(channel);
        this.used[channel] = false;
        instrument.channel = -1;
        instrument.strip = null;
    }

    strip(instrument: Instrument): ChannelStrip {
        return instrument.mixer;
    }

    // Starts the engine. Safe to call once the instruments are added; more
    // can still be added afterwards.
    start(): void {
        if (this.handle != null) return;
        this.handle = Audio.start(() => new Engine(), this.link);
        this.flush();
    }

    // Stops the engine and lets go of it.
    stop(): void {
        this.transport.playing = false;
        let handle = this.handle;
        if (handle != null) {
            handle.stop();
            handle.release();
            this.handle = null;
        }
    }

    get running(): bool {
        return this.handle != null && this.failure.length == 0;
    }

    // Engine time in seconds.
    now(): f64 {
        return this.status.time;
    }

    // Once per frame.
    update(): void {
        let latest = this.link.status.latest();
        if (latest != null) {
            this.status = latest.value;
        }
        let handle = this.handle;
        if (handle != null) {
            let failed = handle.failed;
            if (failed != null) {
                this.failure = failed;
                if (this.restarts < 3) {
                    console.warn("audio engine failed, restarting: " + failed);
                    this.restarts++;
                    handle.release();
                    this.handle = null;
                    this.failure = "";
                    this.status = new Status();
                    for (let i = 0; i < this.instruments.length; i++) this.instruments[i].resend();
                    this.mixer.forgetSent();
                    this.start();
                    return;
                }
            }
        }
        this.flush();
        this.transport.update();
    }

    flush(): void {
        for (let i = 0; i < this.instruments.length; i++) {
            this.instruments[i].flush(this.link);
        }
        this.mixer.flush(this.link);
    }

    // Peak level of an instrument's strip over the last block.
    level(instrument: Instrument): f64 {
        let c = instrument.channel;
        if (c < 0 || c >= MAX_CHANNELS) return 0;
        return <f64>this.status.levels[c];
    }

    send(cmd: Cmd): void {
        if (!this.link.commands.send(cmd)) {
            console.warn("audio command ring is full; dropped a command");
        }
    }

    // Hands one event to the engine at an engine time. Returns the note id.
    schedule(channel: i32, time: f64, event: Event, tempo: Tempo): i32 {
        if (channel < 0) return -1;
        let cmd = new Cmd();
        cmd.channel = channel;
        cmd.time = time;
        if (event.kind == EventKind.param) {
            cmd.kind = CmdKind.param;
            cmd.id = event.param;
            cmd.a = <f32>event.value;
            this.send(cmd);
            return -1;
        }
        let id = this.nextId++;
        cmd.kind = CmdKind.note;
        cmd.id = id;
        cmd.a = <f32>event.midi;
        cmd.b = <f32>event.velocity;
        cmd.c = <f32>event.pan;
        cmd.d = <f32>event.bend;
        cmd.e = <f32>tempo.seconds(event.bendBeats);
        cmd.f = <f32>event.vibrato;
        cmd.g = <f32>event.brightness;
        cmd.h = <f32>event.extra;
        cmd.i = event.hold ? 0 : <f32>Math.max(0.005, tempo.seconds(event.length));
        cmd.j = <f32>event.glideFrom;
        this.send(cmd);
        return id;
    }

    noteOff(channel: i32, id: i32, time: f64): void {
        let cmd = new Cmd();
        cmd.kind = CmdKind.noteOff;
        cmd.channel = channel;
        cmd.id = id;
        cmd.time = time;
        this.send(cmd);
    }

    // Releases every note of a channel, or of all channels with -1.
    allOff(channel: i32 = -1): void {
        let cmd = new Cmd();
        cmd.kind = CmdKind.allOff;
        cmd.channel = channel;
        this.send(cmd);
    }

    // Drops every scheduled note that has not started yet.
    clearScheduled(): void {
        let cmd = new Cmd();
        cmd.kind = CmdKind.clear;
        this.send(cmd);
    }

    // Stops the song and every sounding note.
    panic(): void {
        this.transport.stop();
        this.clearScheduled();
        this.allOff(-1);
        for (let i = 0; i < this.live.length; i++) {
            this.live[i].cursor = 0;
            this.live[i].origin = 0;
        }
    }
}
