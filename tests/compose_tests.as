// The compose model and player, headless: the engine clock is simulated by
// setting the studio's status time.

import { Tests } from "rive/test";
import { Studio } from "../studio/studio";
import { Scene, Prop, Interp, Op, Quantize, ANY_STATE } from "../compose/scene";
import { Player } from "../compose/player";
import { buildDemoScene } from "../compose/demo";
import { GrandPiano } from "../instruments/keys";
import { DrumKit, Groove } from "../instruments/drums";
import { chord } from "../music/chord";
import { Dur } from "../music/time";

@editTime
function at(studio: Studio, seconds: f64): void {
    studio.status.time = seconds;
}

export class ComposeTests extends Tests {
    override run(): void {
        group("scene", () => {
            test("nodes nest; instruments get channels and give them back", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                let group = scene.root.addMix("Group");
                let piano = group.addInstrument(new GrandPiano());
                expect.that(piano.depth).is(2);
                expect.that(studio.instruments.length).is(1);
                expect.that(scene.nodes().length).is(3);
                group.remove();
                expect.that(studio.instruments.length).is(0);
                expect.that(scene.nodes().length).is(1);
                let again = scene.root.addInstrument(new GrandPiano());
                expect.that(again.instrument!.channel).is(0);
            });
            test("keyframes hold, ramp and ease", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                let a = scene.addAnimation("A", 1);
                a.key(scene.root, Prop.volume, 0, 0);
                a.key(scene.root, Prop.volume, 2, 1);
                let track = a.findTrack(scene.root, Prop.volume)!;
                expect.that(track.valueAt(1)).is(0.5);
                expect.that(track.valueAt(3)).is(1);
                track.keys[0].interp = Interp.hold;
                expect.that(track.valueAt(1.9)).is(0);
                track.keys[0].interp = Interp.smooth;
                expect.that(track.valueAt(0.5)).is(0.15625);
            });
            test("instruments write their play functions into an animation", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                let kit = new DrumKit();
                let drums = scene.root.addInstrument(kit);
                let groove = scene.addAnimation("Groove", 2);
                groove.write(drums);
                kit.groove(Groove.rock, 2);
                scene.done();
                let notes = groove.findNotes(drums)!;
                expect.that(notes.events.length > 20).is(true);
                expect.that(kit.score == kit.live).is(true);
            });
        });
        group("player", () => {
            test("values: binding over animation over base; mix flattens", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                let group = scene.root.addMix("Group");
                let piano = group.addInstrument(new GrandPiano());
                group.mix[Prop.volume] = 0.5;
                piano.mix[Prop.volume] = 0.8;
                group.mix[Prop.lowpass] = 2000;
                let player = new Player(scene);
                player.apply(0);
                let strip = piano.instrument!.mixer;
                expect.that(strip.volume).is(0.4);
                expect.that(strip.lowpass).is(2000);
                group.mix[Prop.mute] = 1;
                player.apply(0);
                expect.that(strip.mute).is(true);
                let energy = scene.viewModel.number("energy", 0.5);
                scene.bind(group, Prop.volume, energy);
                group.mix[Prop.mute] = 0;
                player.apply(0);
                expect.that(strip.volume).is(0.8 * 0.75);
            });
            test("the state machine switches on the bar after a condition", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                scene.tempo.bpm = 120; // a bar is 2 s
                let piano = new GrandPiano();
                let node = scene.root.addInstrument(piano);
                let a = scene.addAnimation("A", 1);
                let b = scene.addAnimation("B", 1);
                a.write(node);
                piano.chord(chord("C"), Dur.whole);
                scene.done();
                let go = scene.viewModel.boolean("go");
                let layer = scene.machine.layers[0];
                let sa = layer.addState(0);
                let sb = layer.addState(1);
                layer.connect(sa, sb).when(go, Op.equal, 1).at(Quantize.bar);
                let player = new Player(scene);
                at(studio, 0);
                player.play();
                player.update();
                expect.that(studio.link.commands.used > 0).is(true);
                at(studio, 0.5);
                scene.viewModel.set(go, 1);
                player.update();
                expect.that(player.pendingTarget(0)).is(sb);
                at(studio, 1.5);
                player.update();
                expect.that(player.currentState(0)).is(sa);
                at(studio, 2.5);
                player.update();
                expect.that(player.currentState(0)).is(sb);
            });
            test("triggers fire once; any-state transitions; end quantize", (expect) => {
                let studio = new Studio();
                let scene = new Scene(studio);
                scene.tempo.bpm = 120;
                scene.root.addInstrument(new GrandPiano());
                scene.addAnimation("A", 1);
                scene.addAnimation("B", 2);
                let hit = scene.viewModel.trigger("hit");
                let layer = scene.machine.layers[0];
                let sa = layer.addState(0);
                let sb = layer.addState(1);
                layer.connect(ANY_STATE, sb).when(hit, Op.equal, 1).at(Quantize.immediate);
                layer.connect(sb, sa).at(Quantize.end);
                let player = new Player(scene);
                at(studio, 0);
                player.play();
                player.update();
                scene.viewModel.fire(hit);
                at(studio, 0.1);
                player.update();
                expect.that(scene.viewModel.properties[hit].fired).is(false);
                at(studio, 1);
                player.update();
                expect.that(player.currentState(0)).is(sb);
                // B is two bars (4 s) and goes back to A at its end.
                at(studio, 4);
                player.update();
                expect.that(player.currentState(0)).is(sb);
                at(studio, 6);
                player.update();
                expect.that(player.currentState(0)).is(sa);
            });
            test("the demo scene builds and runs", (expect) => {
                let studio = new Studio();
                let scene = buildDemoScene(studio);
                expect.that(scene.animations.length).is(6);
                expect.that(scene.machine.layers.length).is(2);
                expect.that(scene.instrumentNodes().length).is(6);
                let player = new Player(scene);
                at(studio, 0);
                player.play();
                for (let i = 0; i < 40; i++) {
                    at(studio, <f64>i * 0.25);
                    if (i == 10) scene.viewModel.set(scene.viewModel.find("energy"), 0.5);
                    player.update();
                }
                // energy > 0.4: Intro went to Groove on a bar line.
                let groove = scene.animations.indexOf(scene.animation("Groove")!);
                expect.that(scene.machine.layers[0].states[player.currentState(0)].animation).is(groove);
            });
        });
    }
}
