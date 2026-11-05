// The demo scene the compose tab opens with, written with the scene API.
//
//   Master
//   ├─ Rhythm        Drums, Bass
//   ├─ Harmony       Keys, Pad, Bells
//   └─ Lead
//
// Animations Intro, Groove, Peak and Breakdown on the "Song" layer, Silence
// and Sparkle on the "Bells" layer. The view model drives it: `energy` moves
// between Intro and Groove (and brings the bells in), `lead` toggles the
// Peak, `drop` jumps to the Breakdown from anywhere.

import { Scene, SceneNode, Prop, Interp, Op, Quantize, ANY_STATE } from "./scene";
import { instrumentTypeOf } from "./kinds";
import { Studio } from "../studio/studio";
import { ElectricPiano, ElectricPianoPreset } from "../instruments/keys";
import { CrystalBell } from "../instruments/mallets";
import { FingerBass } from "../instruments/strings";
import { Lead, LeadPreset, Pad } from "../instruments/synths";
import { DrumKit } from "../instruments/drums";
import { Instrument } from "../instruments/instrument";
import { Chord, chord } from "../music/chord";
import { n } from "../music/pitch";
import { Arp } from "../music/phrase";
import { Dur, Velocity } from "../music/time";
import { fx } from "../studio/score";

function add(parent: SceneNode, instrument: Instrument, name: string): SceneNode {
    return parent.addInstrument(instrument, name, instrumentTypeOf(instrument));
}

export function buildDemoScene(studio: Studio): Scene {
    let scene = new Scene(studio);
    scene.tempo.bpm = 96;
    let master = scene.root;

    let rhythm = master.addMix("Rhythm");
    let kit = new DrumKit();
    let drums = add(rhythm, kit, "Drums");
    let bassist = new FingerBass();
    let bass = add(rhythm, bassist, "Bass");

    let harmony = master.addMix("Harmony");
    harmony.mix[Prop.reverb] = 0.2;
    let ep = new ElectricPiano();
    ep.preset(ElectricPianoPreset.suitcase);
    let keys = add(harmony, ep, "Keys");
    let pads = new Pad();
    let pad = add(harmony, pads, "Pad");
    pad.mix[Prop.volume] = 0.55;
    let crystal = new CrystalBell();
    let bells = add(harmony, crystal, "Bells");
    bells.mix[Prop.delay] = 0.3;

    let soloist = new Lead();
    soloist.preset(LeadPreset.sawLead);
    let lead = add(master, soloist, "Lead");
    lead.mix[Prop.volume] = 0.6;
    lead.mix[Prop.delay] = 0.25;
    lead.mix[Prop.reverb] = 0.2;

    let changes: Array<Chord> = [chord("Am9", 3), chord("Fmaj9", 3)];

    // Intro: keys and pad behind a closed filter that opens, soft hats.
    let intro = scene.addAnimation("Intro", 2);
    intro.write(keys);
    for (let i = 0; i < 2; i++) ep.comp(changes[i], "x.....x...x.....", Dur.sixteenth, Velocity.p);
    intro.write(pad);
    for (let i = 0; i < 2; i++) pads.chord(changes[i], Dur.whole, Velocity.p);
    intro.write(drums);
    kit.beat("hat: x.o.x.o.x.o.x.o.", Dur.sixteenth, Velocity.mp);
    kit.beat("hat: x.o.x.o.x.o.x.ox", Dur.sixteenth, Velocity.mp);
    intro.key(harmony, Prop.lowpass, 0, 700, Interp.smooth);
    intro.key(harmony, Prop.lowpass, 8, 6000);

    // Groove: the band.
    let groove = scene.addAnimation("Groove", 2);
    writeBand(scene, groove.name, drums, kit, bass, bassist, keys, ep, pad, pads, changes);

    // Peak: the band, a lead line, a little drive on the rhythm.
    let peak = scene.addAnimation("Peak", 2);
    writeBand(scene, peak.name, drums, kit, bass, bassist, keys, ep, pad, pads, changes);
    peak.write(lead);
    soloist.melody("E5:1.5 D5:0.5 C5 A4 | C5:2 E5:1 G5:1", Dur.quarter, Velocity.f);
    peak.key(rhythm, Prop.drive, 0, 0.2, Interp.hold);
    peak.key(lead, Prop.pan, 0, -0.35, Interp.smooth);
    peak.key(lead, Prop.pan, 8, 0.35);

    // Breakdown: the rhythm drops out, the harmony closes down, the lead
    // holds a bent note.
    let breakdown = scene.addAnimation("Breakdown", 2);
    breakdown.write(pad);
    for (let i = 0; i < 2; i++) pads.chord(changes[i], Dur.whole, Velocity.mf);
    breakdown.write(keys);
    for (let i = 0; i < 2; i++) ep.arpeggio(changes[i].inOctave(4), Arp.upDown, Dur.eighth, 1, Velocity.p);
    breakdown.write(lead);
    soloist.play(n("A5"), Dur.whole, Velocity.mf, fx().vibrato(0.3));
    soloist.play(n("G5"), Dur.whole, Velocity.mf, fx().bend(-2, Dur.half));
    breakdown.key(rhythm, Prop.mute, 0, 1, Interp.hold);
    breakdown.key(harmony, Prop.lowpass, 0, 6000, Interp.smooth);
    breakdown.key(harmony, Prop.lowpass, 8, 900);

    // A second layer for the bells.
    let silence = scene.addAnimation("Silence", 1);
    let sparkle = scene.addAnimation("Sparkle", 2);
    sparkle.write(bells);
    for (let i = 0; i < 2; i++) crystal.arpeggio(changes[i].inOctave(5), Arp.up, Dur.eighth, 2, Velocity.p);
    scene.done();

    // The view model, and what follows it.
    let vm = scene.viewModel;
    let energy = vm.number("energy", 0.2);
    let leadOn = vm.boolean("lead", false);
    let drop = vm.trigger("drop");
    scene.bind(bells, Prop.volume, energy);

    let song = scene.machine.layers[0];
    song.name = "Song";
    let sIntro = song.addState(scene.animations.indexOf(intro), 200, 40);
    let sGroove = song.addState(scene.animations.indexOf(groove), 400, 40);
    let sPeak = song.addState(scene.animations.indexOf(peak), 400, 150);
    let sBreak = song.addState(scene.animations.indexOf(breakdown), 200, 150);
    song.entry = sIntro;
    song.connect(sIntro, sGroove).when(energy, Op.greater, 0.4).at(Quantize.bar);
    song.connect(sGroove, sIntro).when(energy, Op.less, 0.2).at(Quantize.bar);
    song.connect(sGroove, sPeak).when(leadOn, Op.equal, 1).at(Quantize.bar);
    song.connect(sPeak, sGroove).when(leadOn, Op.equal, 0).at(Quantize.bar);
    song.connect(ANY_STATE, sBreak).when(drop, Op.equal, 1).at(Quantize.beat);
    song.connect(sBreak, sGroove).at(Quantize.end);

    let layer = scene.machine.addLayer("Bells");
    let sSilence = layer.addState(scene.animations.indexOf(silence), 200, 40);
    let sSparkle = layer.addState(scene.animations.indexOf(sparkle), 400, 40);
    layer.entry = sSilence;
    layer.connect(sSilence, sSparkle).when(energy, Op.greater, 0.6).at(Quantize.bar);
    layer.connect(sSparkle, sSilence).when(energy, Op.lessOrEqual, 0.6).at(Quantize.end);
    return scene;
}

// The groove the Groove and Peak animations share.
function writeBand(scene: Scene, name: string, drums: SceneNode, kit: DrumKit, bass: SceneNode, bassist: FingerBass,
                   keys: SceneNode, ep: ElectricPiano, pad: SceneNode, pads: Pad, changes: Array<Chord>): void {
    let animation = scene.animation(name)!;
    animation.write(drums);
    kit.beat("kick: x.....x...x..... snare: ....x.......x... hat: x.x.x.x.x.x.x.x.", Dur.sixteenth, Velocity.f);
    kit.beat("kick: x.....x...x...x. snare: ....x.......x.oo hat: x.x.x.x.x.x.x...", Dur.sixteenth, Velocity.f);
    animation.write(bass);
    for (let i = 0; i < 2; i++) bassist.groove(changes[i], "x..x..o.x..x..o.", Dur.sixteenth, Velocity.mf, 2);
    animation.write(keys);
    for (let i = 0; i < 2; i++) ep.comp(changes[i], "x..x..x...x.x...", Dur.sixteenth, Velocity.mp);
    animation.write(pad);
    for (let i = 0; i < 2; i++) pads.chord(changes[i], Dur.whole, Velocity.p);
}
