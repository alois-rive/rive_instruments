// Composition: a `Song` is a tempo, a meter and one `Track` per instrument.
//
//   let song = new Song("Evening", 92);
//   song.track(keys);                  // keys now writes into its track
//   keys.chord(chord("Am7"), Dur.whole);
//   keys.chord(chord("D9"), Dur.whole);
//   song.track(drums);
//   drums.groove(Groove.bossa, 2);
//   studio.transport.play(song);       // also hands the instruments back
//
// Tracks keep the events their instrument writes, in beats; the transport
// schedules them against the engine clock a little ahead of time.

import { Instrument } from "../instruments/instrument";
import { Event, Score } from "./score";
import { Meter, Tempo } from "../music/time";

export class Track extends Score {
    instrument: Instrument;
    events: Array<Event> = new Array<Event>();
    meter: Meter;
    // Where the current section started (the last `bar`), for `repeat`.
    mark: f64 = 0;

    constructor(instrument: Instrument, meter: Meter) {
        super();
        this.instrument = instrument;
        this.meter = meter;
    }

    override write(channel: i32, event: Event): i32 {
        this.events.push(event.clone());
        return -1;
    }

    // Moves the cursor to the start of a bar, counting from 1.
    bar(number: f64): Track {
        this.cursor = (number - 1) * this.meter.beatsPerBar;
        this.mark = this.cursor;
        return this;
    }

    // Repeats what was written since the last `bar` (the whole track if
    // none) `times` more times, back to back, and moves the cursor past it.
    repeat(times: i32 = 1): Track {
        let from = this.mark;
        let span = this.cursor - from;
        if (span <= 0) return this;
        let count = this.events.length;
        for (let t = 1; t <= times; t++) {
            for (let i = 0; i < count; i++) {
                let event = this.events[i];
                if (event.beat < from || event.beat >= from + span) continue;
                let copy = event.clone();
                copy.beat += span * <f64>t;
                this.events.push(copy);
            }
        }
        this.cursor = from + span * <f64>(times + 1);
        return this;
    }

    // The beat the last event ends on, or the cursor if that is later.
    get end(): f64 {
        let end = this.cursor;
        for (let i = 0; i < this.events.length; i++) {
            let e = this.events[i];
            end = Math.max(end, e.beat + (e.hold ? 0 : e.length));
        }
        return end;
    }

    sort(): void {
        this.events.sort((a: Event, b: Event): i32 => a.beat < b.beat ? -1 : a.beat > b.beat ? 1 : 0);
    }
}

export class Song {
    name: string;
    tempo: Tempo;
    meter: Meter;
    tracks: Array<Track> = new Array<Track>();
    // Loop the song until stopped.
    loop: bool = false;
    // Length in beats; 0 measures the tracks, rounded up to whole bars.
    length: f64 = 0;

    constructor(name: string, bpm: f64 = 120, meter: Meter = Meter.common) {
        this.name = name;
        this.tempo = new Tempo(bpm);
        this.meter = meter;
    }

    // Points `instrument` at its track in this song (making one the first
    // time) with the cursor at `bar`. Everything it plays from now on is
    // written into the song.
    track(instrument: Instrument, bar: f64 = 1): Track {
        let found: Track? = null;
        for (let i = 0; i < this.tracks.length; i++) {
            if (this.tracks[i].instrument == instrument) {
                found = this.tracks[i];
                break;
            }
        }
        let track = found != null ? found : new Track(instrument, this.meter);
        if (found == null) this.tracks.push(track);
        track.bar(bar);
        instrument.score = track;
        return track;
    }

    // Beats in `count` bars of this song's meter.
    bars(count: f64): f64 {
        return count * this.meter.beatsPerBar;
    }

    // The song's length in beats.
    get duration(): f64 {
        if (this.length > 0) return this.length;
        let end: f64 = 0;
        for (let i = 0; i < this.tracks.length; i++) {
            end = Math.max(end, this.tracks[i].end);
        }
        let bar = this.meter.beatsPerBar;
        return Math.ceil(end / bar - 0.0001) * bar;
    }

    get seconds(): f64 {
        return this.tempo.seconds(this.duration);
    }

    // Hands every instrument back to its live score.
    finish(): void {
        for (let i = 0; i < this.tracks.length; i++) {
            let instrument = this.tracks[i].instrument;
            instrument.score = instrument.live;
            this.tracks[i].sort();
        }
    }
}
