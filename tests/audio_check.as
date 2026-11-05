// A render check for every instrument, written as a song: each instrument
// gets one bar (2 s at 120 bpm), playing A (pitched) or its first hits
// (drums). Render and inspect it with:
//
//   tools/rive . --artboard=tests/audio_check --render-audio=build/check.wav --advance=44s
//   tools/analyze_wav.py build/check.wav --window 0.5

import { Layout, Context } from "rive/host";
import { Renderer } from "rive/renderer";
import { Studio } from "../studio/studio";
import { Song } from "../studio/song";
import { Band } from "../instruments/catalog";
import { Melodic } from "../instruments/instrument";
import { DrumKit } from "../instruments/drums";
import { Piece } from "../engine/protocol";
import { n } from "../music/pitch";
import { Dur, Velocity } from "../music/time";

export class AudioCheck extends Layout {
    studio: Studio = new Studio();
    band: Band? = null;
    started: bool = false;

    override init(context: Context): bool {
        if (this.band == null) {
            let band = new Band(this.studio);
            this.band = band;
            // Dry, so each slot's pitch reads cleanly.
            this.studio.mixer.reverb.level = 0;
            this.studio.mixer.delay.level = 0;
            this.studio.start();
        }
        return true;
    }

    override advance(seconds: f64): bool {
        this.studio.update();
        let band = this.band;
        if (!this.started && band != null) {
            this.started = true;
            let song = new Song("check", 120);
            for (let i = 0; i < band.all.length; i++) {
                let instrument = band.all[i];
                song.track(instrument, <f64>(i + 1));
                if (instrument instanceof DrumKit) {
                    let kit = <DrumKit>instrument;
                    kit.hit(Piece.kick, Velocity.f);
                    kit.hit(Piece.snare, Velocity.f, Dur.half);
                    kit.hit(Piece.closedHat, Velocity.f, Dur.whole * 0.75);
                } else {
                    let melodic = <Melodic>instrument;
                    let low = instrument.family == "Bass";
                    melodic.play(low ? n("A2") : n("A4"), Dur.half, Velocity.f);
                }
            }
            this.studio.transport.play(song, 0);
        }
        return true;
    }

    override draw(renderer: Renderer): void {}
}
