import { Tests } from "rive/test";
import { Note, PitchClass, n, notes, midiToHz } from "../music/pitch";
import { Chord, ChordQuality, chord } from "../music/chord";
import { Scale, ScaleType, progression, scale } from "../music/scale";
import { Dur, Rhythm, Tempo } from "../music/time";
import { Arp, arpeggiate, parseMelody } from "../music/phrase";

@editTime
function midis(list: Array<Note>): string {
    let out = "";
    for (let i = 0; i < list.length; i++) {
        if (i > 0) out += " ";
        out += (<i32>list[i].midi).toString();
    }
    return out;
}

export class MusicTests extends Tests {
    override run(): void {
        group("notes", () => {
            test("parses names", (expect) => {
                expect.that(n("C4").midi).is(60);
                expect.that(n("A4").midi).is(69);
                expect.that(n("c#3").midi).is(49);
                expect.that(n("Bb2").midi).is(46);
                expect.that(n("B-1").midi).is(11);
                expect.that(n("E").midi).is(64);
            });
            test("names and frequency", (expect) => {
                expect.that(n("F#5").name).is("F#5");
                expect.that(n("Db4").name).is("C#4");
                expect.that(Math.round(n("A4").frequency)).is(440);
                expect.that(Math.round(midiToHz(81))).is(880);
                expect.that(n("G3").pitchClass == PitchClass.G).is(true);
                expect.that(n("G3").octave).is(3);
            });
            test("lists", (expect) => {
                expect.that(midis(notes("C4 E4 G4"))).is("60 64 67");
            });
        });
        group("chords", () => {
            test("parses symbols", (expect) => {
                expect.that(midis(chord("C").notes())).is("60 64 67");
                expect.that(midis(chord("Am7", 3).notes())).is("57 60 64 67");
                expect.that(midis(chord("F#m7b5").notes())).is("66 69 72 76");
                expect.that(midis(chord("G7/B").notes())).is("59 67 71 74 77");
                expect.that(midis(chord("Bbmaj7").notes())).is("70 74 77 81");
                expect.that(chord("Dsus4").quality == ChordQuality.sus4).is(true);
                expect.that(chord("C6/9").quality == ChordQuality.sixNine).is(true);
            });
            test("inversions and names", (expect) => {
                expect.that(midis(chord("C").invert(1).notes())).is("64 67 72");
                expect.that(midis(chord("C").invert(2).notes())).is("67 72 76");
                expect.that(chord("Ebm7").name).is("D#m7");
                let inverted = Chord.fromNotes(notes("E4 G4 C5"));
                expect.that(inverted.name).is("C");
                expect.that(midis(inverted.notes())).is("64 67 72");
                expect.that(Chord.fromNotes(notes("C4 E4 G4 B4")).name).is("Cmaj7");
            });
        });
        group("scales", () => {
            test("degrees", (expect) => {
                let c = Scale.of(PitchClass.C, ScaleType.major);
                expect.that(c.degree(1).midi).is(60);
                expect.that(c.degree(5).midi).is(67);
                expect.that(c.degree(8).midi).is(72);
                expect.that(c.degree(0).midi).is(59);
                expect.that(c.degree(-6).midi).is(48);
                expect.that(midis(scale("D dorian").notes(4))).is("62 64 65 67 69 71 72");
                expect.that(midis(scale("A minor pentatonic").notes(3))).is("57 60 62 64 67");
            });
            test("diatonic chords", (expect) => {
                let c = scale("C major");
                expect.that(c.chord(2).name).is("Dm");
                expect.that(c.chord(5, 4).name).is("G7");
                expect.that(c.chord(7).name).is("Bdim");
                expect.that(c.quantize(n("C#4")).midi).is(60);
            });
            test("progressions", (expect) => {
                let prog = progression("I vi IV V7", scale("G major"), 3);
                expect.that(prog.length).is(4);
                expect.that(prog[1].name).is("Em");
                expect.that(prog[3].name).is("D7");
                expect.that(progression("i bVII bVI V", scale("A minor"))[1].name).is("G");
            });
        });
        group("time", () => {
            test("durations", (expect) => {
                expect.that(Dur.dotted(Dur.quarter)).is(1.5);
                expect.that(Dur.bars(2)).is(8);
                expect.that(new Tempo(120).seconds(4)).is(2);
            });
            test("rhythms", (expect) => {
                expect.that(Rhythm.parse("x..x ..x. X.o.").length).is(12);
                expect.that(Rhythm.euclid(3, 8).toString()).is("x..x..x.");
            });
            test("phrases", (expect) => {
                expect.that(midis(arpeggiate(chord("C").notes(), Arp.upDown))).is("60 64 67 64");
                let m = parseMelody("C4:2 - E4");
                expect.that(m.length).is(3);
                expect.that(m[0].length).is(2);
                expect.that(m[1].note == null).is(true);
            });
        });
    }
}
