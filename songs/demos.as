// Demo compositions, written with the instrument API: each function points
// instruments at their tracks and plays parts into them.

import { Band } from "../instruments/catalog";
import { Song } from "../studio/song";
import { chord, chords } from "../music/chord";
import { n } from "../music/pitch";
import { Scale, ScaleType, progression, scale } from "../music/scale";
import { Dur, Meter, Velocity } from "../music/time";
import { Arp } from "../music/phrase";
import { fx } from "../studio/score";

export const SONG_NAMES: StaticArray<string> = ["Late Night", "Neon Run", "Sunrise Waltz", "Campfire"];

export function buildSong(index: i32, band: Band): Song {
    if (index == 1) return neonRun(band);
    if (index == 2) return sunriseWaltz(band);
    if (index == 3) return campfire(band);
    return lateNight(band);
}

// Lo-fi: electric piano ninths over a lazy half-time beat, walking bass,
// a vibraphone tune on the second pass.
export function lateNight(band: Band): Song {
    let song = new Song("Late Night", 82);
    song.loop = true;
    let changes = chords("Gm9 C9 Fmaj9 Dm9", 3);

    song.track(band.electricPiano);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.electricPiano.comp(changes[i].invert(i % 2), "x..x..x...x.x...", Dur.sixteenth, Velocity.mp);
        }
    }

    song.track(band.bass);
    band.bass.walk(changes, Dur.whole, Velocity.mf, 2);
    band.bass.walk(changes, Dur.whole, Velocity.mf, 2);

    let drums = song.track(band.drums);
    band.drums.swing = 0.18;
    band.drums.beat("kick: x.....x...x..... snare: ....x.......x... hat: x.x.x.x.x.x.x.x.", Dur.sixteenth, Velocity.mf);
    drums.repeat(6);
    band.drums.beat("kick: x.....x...x..... snare: ....x.......x.oo hat: x.x.x.x.x.x.x...", Dur.sixteenth, Velocity.mf);

    song.track(band.pad);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.pad.chord(changes[i].inOctave(3), Dur.whole, Velocity.p);
        }
    }

    song.track(band.vibraphone, 5);
    band.vibraphone.melody("D5:1.5 C5:0.5 A4 G4 | F4:3 - | E4:1.5 F4:0.5 G4 A4 | C5:2 A4:2", Dur.quarter, Velocity.mf);
    band.drums.swing = 0;
    return song;
}

// Synthwave: pulsing bass, pad and brass stabs, a lead with bends and slides.
export function neonRun(band: Band): Song {
    let song = new Song("Neon Run", 112);
    song.loop = true;
    let changes = chords("Am F C G", 3);

    song.track(band.synthBass);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            let root = Scale.of(changes[i].root.pitchClass, ScaleType.naturalMinor);
            band.synthBass.line(root, "1 1 8 1 1 1 8 1 1 1 8 1 1 ^8 5 3", Dur.sixteenth, 1, Velocity.f);
        }
    }

    let beat = song.track(band.machine);
    band.machine.beat("kick: x...x...x...x... clap: ....x.......x... hat: ..x...x...x...x.", Dur.sixteenth);
    beat.repeat(6);
    band.machine.fill(Dur.whole);

    song.track(band.pad);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.pad.chord(changes[i].inOctave(3), Dur.whole, Velocity.p);
        }
    }

    // The gated stabs need a fast attack: synth brass, 16ths.
    song.track(band.brass);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.brass.comp(changes[i].inOctave(4), "x..x..x...x..x.x", Dur.sixteenth, Velocity.p);
        }
    }

    song.track(band.crystal);
    for (let i = 0; i < changes.length * 2; i++) {
        band.crystal.arpeggio(changes[i % 4].inOctave(5), Arp.upDown, Dur.eighth, 2, Velocity.p);
    }

    song.track(band.lead, 5);
    let a = scale("A minor");
    band.lead.play(n("E5"), Dur.half, Velocity.f, fx().vibrato(0.2));
    band.lead.slide(n("E5"), n("G5"), Dur.quarter, Velocity.f);
    band.lead.play(n("A5"), Dur.quarter, Velocity.f);
    band.lead.melody("G5 F5 E5 C5", Dur.quarter, Velocity.f);
    band.lead.bendNote(n("D5"), 2, Dur.whole, Velocity.f);
    band.lead.run(a, 5, 10, 4, Dur.eighth, Velocity.f);
    band.lead.rest(Dur.quarter);
    return song;
}

// A waltz in 3/4: piano oom-pah-pah, swelling strings, flute tune, a harp
// glissando to open and a glockenspiel sparkle to close.
export function sunriseWaltz(band: Band): Song {
    let song = new Song("Sunrise Waltz", 132, Meter.waltz);
    let key = scale("C major");
    let changes = progression("I vi IV V I vi ii V", key, 4);
    let bar = song.bars(1);

    song.track(band.harp);
    band.harp.glissando(key, 1, 15, bar, 3, Velocity.mf);
    for (let i = 1; i < changes.length; i++) {
        band.harp.arpeggio(changes[i].inOctave(3), Arp.up, Dur.quarter, 1, Velocity.p);
    }

    song.track(band.piano);
    for (let i = 0; i < changes.length; i++) {
        let c = changes[i];
        band.piano.play(c.root.octaveDown(2), Dur.quarter, Velocity.mf);
        band.piano.chord(c.invert(1), Dur.quarter, Velocity.p);
        band.piano.chord(c.invert(1), Dur.quarter, Velocity.p);
    }
    band.piano.chord(chord("C", 3), bar * 2, Velocity.mf);

    song.track(band.strings);
    for (let i = 0; i < changes.length; i++) {
        band.strings.swell(changes[i].inOctave(3), bar, Velocity.mp);
    }
    band.strings.chord(chord("C", 3), bar * 2, Velocity.mp);

    song.track(band.flute, 2);
    band.flute.melody("E5:2 G5 | C6:2 B5 | A5:2 F5 | D5:3", Dur.quarter, Velocity.mf);
    band.flute.melody("E5 F5 G5 | A5:2 G5 | F5 E5 D5 | C5:3", Dur.quarter, Velocity.mf);

    song.track(band.glockenspiel, 9);
    band.glockenspiel.sparkle(key, 5, Dur.sixteenth, Velocity.mp);
    band.glockenspiel.play(n("C7"), bar, Velocity.mf);
    return song;
}

// Campfire: strummed guitar, a kalimba, shaker and a round bass.
export function campfire(band: Band): Song {
    let song = new Song("Campfire", 100);
    song.loop = true;
    let changes = chords("G D Em C", 3);

    song.track(band.guitar);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.guitar.strumPattern(changes[i], "D.DU.UDU", Dur.eighth, Velocity.mf);
        }
    }

    song.track(band.bass);
    for (let pass = 0; pass < 2; pass++) {
        for (let i = 0; i < changes.length; i++) {
            band.bass.groove(changes[i], "x..x..o.x.......", Dur.sixteenth, Velocity.mf, 2);
        }
    }

    let drums = song.track(band.drums);
    band.drums.swing = 0;
    band.drums.beat("kick: x.......x.x..... rim: ....x.......x... shaker: xoxoxoxoxoxoxoxo", Dur.sixteenth, Velocity.mf);
    drums.repeat(7);

    song.track(band.kalimba, 5);
    for (let i = 0; i < changes.length; i++) {
        band.kalimba.thumbs(changes[i].inOctave(4).withInterval(12), Dur.eighth, 2, Velocity.mf);
    }
    return song;
}
