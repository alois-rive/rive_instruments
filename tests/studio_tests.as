// The composition layer, headless: instruments writing into song tracks.
// No engine runs here; the tests read the events the tracks keep.

import { Tests } from "rive/test";
import { Song, Track } from "../studio/song";
import { Event, EventKind, fx } from "../studio/score";
import { GrandPiano, Organ, OrganPreset, PianoPreset } from "../instruments/keys";
import { Studio } from "../studio/studio";
import { Band } from "../instruments/catalog";
import { AcousticGuitar, FingerBass, Strum } from "../instruments/strings";
import { SynthBass } from "../instruments/synths";
import { DrumKit, DrumMachine, DrumPreset, Groove, pieceNamed } from "../instruments/drums";
import { Marimba } from "../instruments/mallets";
import { Arp } from "../music/phrase";
import { chord, chords } from "../music/chord";
import { n } from "../music/pitch";
import { scale } from "../music/scale";
import { Dur, Meter, Velocity } from "../music/time";
import { DrumP, ModalP, OrganP, Piece } from "../engine/protocol";

@editTime
function notesOf(track: Track): Array<Event> {
    let out = new Array<Event>();
    for (let i = 0; i < track.events.length; i++) {
        if (track.events[i].kind == EventKind.note) out.push(track.events[i]);
    }
    return out;
}

@editTime
function midis(events: Array<Event>): string {
    let out = "";
    for (let i = 0; i < events.length; i++) {
        if (i > 0) out += " ";
        out += (<i32>events[i].midi).toString();
    }
    return out;
}

@editTime
function beats(events: Array<Event>): string {
    let out = "";
    for (let i = 0; i < events.length; i++) {
        if (i > 0) out += " ";
        out += events[i].beat.toString();
    }
    return out;
}

@editTime
function count(events: Array<Event>, extra: i32): i32 {
    let total = 0;
    for (let i = 0; i < events.length; i++) {
        if (events[i].extra == extra) total++;
    }
    return total;
}

export class StudioTests extends Tests {
    override run(): void {
        group("phrases", () => {
            test("play moves the cursor, chords stay together", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let track = song.track(piano);
                piano.play(n("C4"), Dur.quarter);
                piano.play(n("E4"), Dur.half);
                piano.chord(chord("G7"), Dur.whole);
                let notes = notesOf(track);
                expect.that(midis(notes)).is("60 64 67 71 74 77");
                expect.that(beats(notes)).is("0.0 1.0 3.0 3.0 3.0 3.0");
                expect.that(track.cursor).is(7);
            });
            test("melody notation with lengths and rests", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let track = song.track(piano);
                piano.melody("C4:2 - E4 G4:0.5", Dur.quarter);
                let notes = notesOf(track);
                expect.that(midis(notes)).is("60 64 67");
                expect.that(beats(notes)).is("0.0 3.0 4.0");
                expect.that(track.cursor).is(4.5);
            });
            test("arpeggio and scale run", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let track = song.track(piano);
                piano.arpeggio(chord("Am"), Arp.down, Dur.eighth, 2);
                piano.run(scale("C major"), 1, 3, 4, Dur.sixteenth);
                expect.that(midis(notesOf(track))).is("76 72 69 76 72 69 60 62 64");
                expect.that(track.cursor).is(3.75);
            });
            test("per-note effects ride on the events", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let track = song.track(piano);
                piano.play(n("A4"), Dur.half, Velocity.f, fx().vibrato(0.3).bend(2, Dur.quarter).pan(-0.5));
                let e = notesOf(track)[0];
                expect.that(e.vibrato).is(0.3);
                expect.that(e.bend).is(2);
                expect.that(e.bendBeats).is(1);
                expect.that(e.pan).is(-0.5);
                expect.that(e.velocity).is(Velocity.f);
            });
        });
        group("instruments", () => {
            test("guitar strums low to high, then high to low", (expect) => {
                let song = new Song("t", 120);
                let guitar = new AcousticGuitar();
                let track = song.track(guitar);
                guitar.strum(chord("E"), Strum.down, Dur.half);
                guitar.strum(chord("E"), Strum.up, Dur.half);
                let notes = notesOf(track);
                expect.that(notes.length).is(12);
                expect.that(notes[0].midi).is(40);
                expect.that(notes[0].beat < notes[1].beat).is(true);
                expect.that(notes[6].midi > notes[7].midi).is(true);
                expect.that(track.cursor).is(4);
            });
            test("fingerpicking follows the digits", (expect) => {
                let song = new Song("t", 120);
                let guitar = new AcousticGuitar();
                let track = song.track(guitar);
                guitar.pick(chord("C"), "0 2 1 .", Dur.eighth);
                let notes = notesOf(track);
                let voicing = guitar.voicing(chord("C"));
                expect.that(notes.length).is(3);
                expect.that(notes[1].midi).is(voicing[2].midi);
                expect.that(track.cursor).is(2);
            });
            test("bass walks to the next root", (expect) => {
                let song = new Song("t", 120);
                let bass = new FingerBass();
                let track = song.track(bass);
                bass.walk(chords("C F"), Dur.whole);
                let notes = notesOf(track);
                expect.that(notes.length).is(8);
                expect.that(notes[0].midi).is(36);
                // The step before F2 (41) approaches it from a semitone below.
                expect.that(notes[3].midi).is(40);
                expect.that(notes[4].midi).is(41);
            });
            test("synth bass degree lines: accidentals, rests, holds, slides", (expect) => {
                let song = new Song("t", 120);
                let bass = new SynthBass();
                let track = song.track(bass);
                bass.line(scale("A minor"), "1 . b3 ~ ^5", Dur.quarter, 2);
                let notes = notesOf(track);
                expect.that(midis(notes)).is("45 47 52");
                // b3 is held for two steps and overlaps the slide into 5.
                expect.that(notes[1].length > 2).is(true);
                expect.that(track.cursor).is(5);
            });
            test("drum rows layer and move the cursor once", (expect) => {
                let song = new Song("t", 120);
                let drums = new DrumKit();
                let track = song.track(drums);
                drums.beat("kick: x...x... snare: ....x... hat: xxxxxxxx", Dur.eighth);
                let notes = notesOf(track);
                expect.that(count(notes, Piece.kick)).is(2);
                expect.that(count(notes, Piece.snare)).is(1);
                expect.that(count(notes, Piece.closedHat)).is(8);
                expect.that(track.cursor).is(4);
                drums.groove(Groove.rock, 2);
                expect.that(track.cursor).is(12);
                expect.that(pieceNamed("open")).is(Piece.openHat);
            });
            test("mallet tremolo fills its length", (expect) => {
                let song = new Song("t", 120);
                let marimba = new Marimba();
                let track = song.track(marimba);
                marimba.tremolo(n("C5"), Dur.whole, 8);
                expect.that(notesOf(track).length).is(32);
                expect.that(track.cursor).is(4);
            });
        });
        group("controls", () => {
            test("controls clamp and write their parameter", (expect) => {
                let piano = new GrandPiano();
                piano.hammer = 4;
                expect.that(piano.hammer).is(1);
                expect.that(piano.get(ModalP.hardness)).is(1);
            });
            test("organ registrations pull the drawbars", (expect) => {
                let organ = new Organ();
                organ.registration("808000000");
                expect.that(organ.get(OrganP.drawbar)).is(8);
                expect.that(organ.get(OrganP.drawbar + 1)).is(0);
                expect.that(organ.get(OrganP.drawbar + 2)).is(8);
                let choice = organ.findControl("Registration")!;
                organ.setControl(choice, 5);
                expect.that(organ.get(OrganP.drawbar + 8)).is(8);
            });
            test("automation is an event at the cursor", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let track = song.track(piano);
                piano.rest(Dur.half);
                piano.pedal(true);
                let e = track.events[0];
                expect.that(e.kind).is(EventKind.param);
                expect.that(e.param).is(ModalP.pedal);
                expect.that(e.beat).is(2);
            });
        });
        group("presets", () => {
            test("every preset of every instrument applies", (expect) => {
                let studio = new Studio();
                let band = new Band(studio);
                let total = 0;
                for (let i = 0; i < band.all.length; i++) {
                    let instrument = band.all[i];
                    expect.that(instrument.presets.length >= 3).is(true);
                    for (let p = 0; p < instrument.presets.length; p++) {
                        instrument.applyPreset(p);
                        expect.that(instrument.activePreset).is(p);
                        total++;
                    }
                    instrument.applyPreset(0);
                }
                expect.that(total > 80).is(true);
            });
            test("typed presets set controls; defaults come back", (expect) => {
                let piano = new GrandPiano();
                piano.preset(PianoPreset.felt);
                expect.that(piano.hammer).is(0.08);
                expect.that(piano.presetName).is("Felt");
                piano.preset(PianoPreset.concertGrand);
                expect.that(piano.hammer).is(0.45);
                let organ = new Organ();
                organ.preset(OrganPreset.flute);
                expect.that(organ.get(OrganP.drawbar)).is(0);
                expect.that(organ.get(OrganP.drawbar + 2)).is(8);
            });
            test("moving a control makes the sound custom", (expect) => {
                let piano = new GrandPiano();
                expect.that(piano.presetName).is("Concert Grand");
                piano.hammer = 0.6;
                expect.that(piano.activePreset).is(-1);
                expect.that(piano.presetName).is("Custom");
            });
            test("both drum instruments share the kits", (expect) => {
                let machine = new DrumMachine();
                expect.that(machine.presetName).is("808");
                machine.preset(DrumPreset.studio);
                expect.that(machine.get(DrumP.boom)).is(0);
                let kit = new DrumKit();
                kit.preset(DrumPreset.tr808);
                expect.that(kit.get(DrumP.boom)).is(<f64><f32>0.75);
            });
        });
        group("songs", () => {
            test("tracks, bars and repeats", (expect) => {
                let song = new Song("t", 90, Meter.waltz);
                let piano = new GrandPiano();
                let track = song.track(piano, 2);
                expect.that(track.cursor).is(3);
                piano.play(n("C4"), Dur.quarter);
                piano.rest(Dur.half);
                track.repeat(2);
                expect.that(notesOf(track).length).is(3);
                expect.that(beats(notesOf(track))).is("3.0 6.0 9.0");
                expect.that(song.duration).is(12);
                expect.that(song.seconds).is(8);
            });
            test("finish hands instruments back to their live score", (expect) => {
                let song = new Song("t", 120);
                let piano = new GrandPiano();
                let live = piano.score;
                song.track(piano);
                expect.that(piano.score == live).is(false);
                song.finish();
                expect.that(piano.score == live).is(true);
            });
        });
    }
}
