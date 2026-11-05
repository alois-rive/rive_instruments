// The README's examples, compiled and run (without starting the engine).

import { Tests } from "rive/test";
import { Studio } from "../studio/studio";
import { Song } from "../studio/song";
import { fx } from "../studio/score";
import { Band } from "../instruments/catalog";
import { Groove } from "../instruments/drums";
import { chord, chords } from "../music/chord";
import { n } from "../music/pitch";
import { scale } from "../music/scale";
import { Dur, Velocity } from "../music/time";

export class ReadmeTests extends Tests {
    override run(): void {
        group("readme", () => {
            test("the opening example plays live", (expect) => {
                let studio = new Studio();
                let band = new Band(studio);
                band.piano.chord(chord("Cmaj7"), Dur.whole);
                band.guitar.strumPattern(chord("G"), "D.DU.UDU");
                band.synthBass.line(scale("A minor"), "1 . 1 8 . ^b7 5 .", Dur.sixteenth);
                band.drums.groove(Groove.funk, 2);
                band.lead.play(n("E5"), Dur.half, Velocity.f, fx().vibrato(0.3).bend(2, Dur.quarter));
                expect.that(band.all.length).is(21);
                expect.that(studio.link.commands.used > 0).is(true);
            });
            test("composing a song", (expect) => {
                let studio = new Studio();
                let band = new Band(studio);
                let song = new Song("Evening", 92);
                song.loop = true;
                song.track(band.electricPiano);
                let changes = chords("Gm9 C9 Fmaj9 Dm9", 3);
                for (let i = 0; i < changes.length; i++) {
                    band.electricPiano.comp(changes[i], "x..x..x...x.x...", Dur.sixteenth);
                }
                let drums = song.track(band.drums);
                band.drums.beat("kick: x.....x...x..... snare: ....x.......x... hat: x.x.x.x.x.x.x.x.");
                drums.repeat(3);
                song.track(band.vibraphone, 5);
                band.vibraphone.melody("D5:1.5 C5:0.5 A4 G4 | F4:3");
                studio.transport.play(song);
                expect.that(song.duration).is(24);
                expect.that(band.vibraphone.score == band.vibraphone.live).is(true);
                expect.that(studio.transport.playing).is(true);
            });
            test("mixing", (expect) => {
                let studio = new Studio();
                let band = new Band(studio);
                let song = new Song("x", 100);
                band.pad.mixer.reverb = 0.4;
                band.synthBass.mixer.drive = 0.3;
                band.strings.mixer.width = 1.5;
                band.drums.mixer.solo = true;
                studio.mixer.reverb.size = 0.85;
                studio.mixer.delay.sync(song.tempo, Dur.dotted(Dur.eighth));
                studio.mixer.master.volume = 0.9;
                expect.that(studio.mixer.delay.time).is(0.45);
                expect.that(studio.mixer.effectiveMute(band.piano.mixer)).is(true);
                expect.that(studio.mixer.effectiveMute(band.drums.mixer)).is(false);
            });
        });
    }
}
