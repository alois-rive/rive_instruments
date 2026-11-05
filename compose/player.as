// Plays a scene: runs its state machine (or previews one animation), sends
// the note tracks to the engine ahead of time, and every frame applies the
// node properties to the instruments.
//
// A property's value is, in order of priority: its view model binding, the
// animation playing on the highest layer that keys it, its base value.
//
// Mix nodes are flattened onto the channel strips of the instruments under
// them: volumes and widths multiply, pans and sends add, the tightest filter
// and the strongest drive and chorus win, and a muted mix mutes everything
// below it. Filters are linear, so a mix node's low pass on each instrument
// sounds the same as on their sum; drive is the one approximation.
//
// Transitions are quantized to a beat, a bar or the end of the animation
// and always land after what is already scheduled, so switching animation
// never has to take back a note.

import { Studio } from "../studio/studio";
import { Animation, Layer, Prop, Scene, SceneNode, VmType, Quantize, ANY_STATE, EXIT_STATE } from "./scene";
import { Mix } from "../engine/protocol";

export class LayerRun {
    layer: Layer;
    // The animation index a preview plays, or -1 for the layer's states.
    fixed: i32 = -1;
    // The state notes are being scheduled for, and the engine time of its
    // beat 0.
    state: i32 = -1;
    start: f64 = 0;
    // Engine time up to which notes have been sent.
    scheduled: f64 = 0;
    // A transition on its way: the target and when it lands.
    next: i32 = -1;
    switchAt: f64 = Infinity;
    // The state heard until `start` (the switch is scheduled ahead).
    previous: i32 = -1;
    previousStart: f64 = 0;

    constructor(layer: Layer) {
        this.layer = layer;
    }
}

class Acc {
    gain: f64 = 1;
    pan: f64 = 0;
    reverb: f64 = 0;
    delay: f64 = 0;
    mute: bool = false;
    drive: f64 = 0;
    lowpass: f64 = 20000;
    highpass: f64 = 20;
    chorus: f64 = 0;
    width: f64 = 1;

    copy(): Acc {
        let a = new Acc();
        a.gain = this.gain;
        a.pan = this.pan;
        a.reverb = this.reverb;
        a.delay = this.delay;
        a.mute = this.mute;
        a.drive = this.drive;
        a.lowpass = this.lowpass;
        a.highpass = this.highpass;
        a.chorus = this.chorus;
        a.width = this.width;
        return a;
    }
}

export class Player {
    scene: Scene;
    studio: Studio;
    playing: bool = false;
    runs: Array<LayerRun> = new Array<LayerRun>();
    // How far ahead notes are sent, in seconds.
    lookahead: f64 = 0.25;
    // While stopped: the animation and beat the editor previews.
    scrubAnimation: i32 = -1;
    scrubBeat: f64 = 0;

    constructor(scene: Scene) {
        this.scene = scene;
        this.studio = scene.studio;
    }

    // Runs the state machine: every layer from its entry state.
    play(): void {
        this.stop();
        let layers = this.scene.machine.layers;
        let start = this.studio.now() + this.studio.latency + 0.05;
        this.runs = new Array<LayerRun>();
        for (let i = 0; i < layers.length; i++) {
            let layer = layers[i];
            if (layer.states.length == 0) continue;
            let run = new LayerRun(layer);
            run.state = min<i32>(layer.entry, layer.states.length - 1);
            run.start = start;
            run.scheduled = start;
            this.runs.push(run);
        }
        this.playing = this.runs.length > 0;
    }

    // Loops one animation on its own.
    playAnimation(index: i32): void {
        this.stop();
        if (index < 0 || index >= this.scene.animations.length) return;
        let start = this.studio.now() + this.studio.latency + 0.05;
        let run = new LayerRun(this.scene.machine.layers[0]);
        run.fixed = index;
        run.state = 0;
        run.start = start;
        run.scheduled = start;
        this.runs = new Array<LayerRun>();
        this.runs.push(run);
        this.playing = true;
    }

    get previewing(): bool {
        return this.playing && this.runs.length == 1 && this.runs[0].fixed >= 0;
    }

    stop(): void {
        if (this.playing) {
            this.studio.clearScheduled();
            let nodes = this.scene.instrumentNodes();
            for (let i = 0; i < nodes.length; i++) {
                let instrument = nodes[i].instrument;
                if (instrument != null) this.studio.allOff(instrument.channel);
            }
        }
        this.playing = false;
        this.runs = new Array<LayerRun>();
    }

    animationOf(run: LayerRun, state: i32): Animation? {
        let index = run.fixed >= 0 ? run.fixed : (state >= 0 && state < run.layer.states.length ? run.layer.states[state].animation : -1);
        if (index < 0 || index >= this.scene.animations.length) return null;
        return this.scene.animations[index];
    }

    // The animation heard on a run at engine time `t`, and its local beat.
    heardState(run: LayerRun, t: f64): i32 {
        return t >= run.start || run.previous < 0 ? run.state : run.previous;
    }

    localBeat(run: LayerRun, t: f64): f64 {
        let state = this.heardState(run, t);
        let start = state == run.state ? run.start : run.previousStart;
        let animation = this.animationOf(run, state);
        if (animation == null) return 0;
        let beat = Math.max(0, this.scene.tempo.beats(t - start));
        if (animation.loop) return beat % animation.length;
        return Math.min(beat, animation.length);
    }

    // For the editor: which state a layer is in now, and where in it.
    currentState(layerIndex: i32): i32 {
        let layer = this.scene.machine.layers[layerIndex];
        for (let i = 0; i < this.runs.length; i++) {
            if (this.runs[i].layer == layer && this.runs[i].fixed < 0) {
                return this.heardState(this.runs[i], this.studio.now());
            }
        }
        return -1;
    }

    // Beat of the run playing `animation` (or of the first run), or -1.
    playhead(animation: i32): f64 {
        let now = this.studio.now();
        for (let i = 0; i < this.runs.length; i++) {
            let run = this.runs[i];
            let a = this.animationOf(run, this.heardState(run, now));
            if (a != null && this.scene.animations.indexOf(a) == animation) return this.localBeat(run, now);
        }
        return -1;
    }

    pendingTarget(layerIndex: i32): i32 {
        let layer = this.scene.machine.layers[layerIndex];
        for (let i = 0; i < this.runs.length; i++) {
            if (this.runs[i].layer == layer) return this.runs[i].next;
        }
        return -1;
    }

    // Once per frame.
    update(): void {
        if (this.playing) {
            let now = this.studio.now();
            let horizon = now + this.lookahead;
            for (let i = 0; i < this.runs.length; i++) {
                let run = this.runs[i];
                if (run.fixed < 0 && run.next < 0) this.evaluate(run, horizon);
                this.schedule(run, horizon);
            }
            // Triggers last one frame, as in Rive.
            let props = this.scene.viewModel.properties;
            for (let i = 0; i < props.length; i++) props[i].fired = false;
        }
        this.apply(this.studio.now() + this.studio.latency);
    }

    // Looks for a transition out of the run's state and plans when it lands.
    evaluate(run: LayerRun, earliest: f64): void {
        let layer = run.layer;
        let vm = this.scene.viewModel;
        for (let i = 0; i < layer.transitions.length; i++) {
            let t = layer.transitions[i];
            if (run.state < 0) return;
            let fromHere = t.from == run.state || (t.from == ANY_STATE && t.to != run.state);
            let valid = t.to == EXIT_STATE || (t.to >= 0 && t.to < layer.states.length);
            if (!fromHere || !valid) continue;
            if (!t.passes(vm)) continue;
            let tempo = this.scene.tempo;
            let elapsed = Math.max(0, tempo.beats(earliest - run.start));
            let landing = elapsed;
            if (t.quantize == Quantize.beat) {
                landing = Math.ceil(elapsed - 1e-9);
            } else if (t.quantize == Quantize.bar) {
                let bar = this.scene.meter.beatsPerBar;
                landing = Math.ceil(elapsed / bar - 1e-9) * bar;
            } else if (t.quantize == Quantize.end) {
                let animation = this.animationOf(run, run.state);
                let length = animation != null ? animation.length : 1;
                landing = animation != null && !animation.loop && elapsed >= length
                    ? elapsed : Math.ceil(elapsed / length - 1e-9) * length;
            }
            run.next = t.to;
            run.switchAt = run.start + tempo.seconds(landing);
            return;
        }
    }

    // Sends the notes due before `horizon`, switching state on the way.
    schedule(run: LayerRun, horizon: f64): void {
        let guard = 0;
        while (run.scheduled < horizon && guard < 4) {
            guard++;
            let end = Math.min(horizon, run.switchAt);
            this.scheduleRange(run, run.state, run.start, run.scheduled, end);
            run.scheduled = end;
            if (end >= run.switchAt) {
                run.previous = run.state;
                run.previousStart = run.start;
                // Exit leaves the layer silent (state -1).
                run.state = run.next == EXIT_STATE ? -1 : run.next;
                run.start = run.switchAt;
                run.next = -1;
                run.switchAt = Infinity;
            } else {
                break;
            }
        }
    }

    scheduleRange(run: LayerRun, state: i32, start: f64, t0: f64, t1: f64): void {
        let animation = this.animationOf(run, state);
        if (animation == null || t1 <= t0) return;
        let tempo = this.scene.tempo;
        let length = animation.length;
        let b0 = tempo.beats(t0 - start);
        let b1 = tempo.beats(t1 - start);
        if (!animation.loop) b1 = Math.min(b1, length);
        if (b1 <= b0 || length <= 0) return;
        let first = <i32>Math.floor(b0 / length);
        let last = <i32>Math.floor((b1 - 1e-9) / length);
        if (!animation.loop) last = 0;
        for (let k = max<i32>(0, first); k <= last; k++) {
            let offset = <f64>k * length;
            let lo = Math.max(b0 - offset, 0);
            let hi = Math.min(b1 - offset, length);
            for (let n = 0; n < animation.notes.length; n++) {
                let track = animation.notes[n];
                let instrument = track.node.instrument;
                if (instrument == null) continue;
                let events = track.events;
                for (let e = 0; e < events.length; e++) {
                    let event = events[e];
                    if (event.beat >= lo && event.beat < hi) {
                        this.studio.schedule(instrument.channel, start + tempo.seconds(offset + event.beat), event, tempo);
                    }
                }
            }
        }
    }

    // --- Values ----------------------------------------------------------

    // The value of a node property at engine time `t`.
    value(node: SceneNode, key: i32, t: f64): f64 {
        let binding = node.binding(key);
        let vm = this.scene.viewModel;
        if (binding != null && binding.source >= 0 && binding.source < vm.properties.length) {
            let source = vm.properties[binding.source];
            if (node.isToggle(key) || source.type == VmType.boolean) return source.value > 0.5 ? 1 : 0;
            let lo = node.propertyMin(key);
            let hi = node.propertyMax(key);
            // Frequencies follow the binding on a log scale.
            if (key == Prop.lowpass || key == Prop.highpass) return lo * Math.pow(hi / lo, source.value);
            return lo + (hi - lo) * source.value;
        }
        if (this.playing) {
            for (let i = this.runs.length - 1; i >= 0; i--) {
                let run = this.runs[i];
                let animation = this.animationOf(run, this.heardState(run, t));
                if (animation == null) continue;
                let track = animation.findTrack(node, key);
                if (track != null && track.keys.length > 0) return track.valueAt(this.localBeat(run, t));
            }
        } else if (this.scrubAnimation >= 0 && this.scrubAnimation < this.scene.animations.length) {
            let track = this.scene.animations[this.scrubAnimation].findTrack(node, key);
            if (track != null && track.keys.length > 0) return track.valueAt(this.scrubBeat);
        }
        return node.base(key);
    }

    // Applies every property at time `t` to the instruments.
    apply(t: f64): void {
        this.flatten(this.scene.root, new Acc(), t);
    }

    flatten(node: SceneNode, parent: Acc, t: f64): void {
        let acc = parent.copy();
        acc.gain *= this.value(node, Prop.volume, t);
        acc.pan += this.value(node, Prop.pan, t);
        acc.reverb += this.value(node, Prop.reverb, t);
        acc.delay += this.value(node, Prop.delay, t);
        acc.mute = acc.mute || this.value(node, Prop.mute, t) > 0.5;
        acc.drive = Math.max(acc.drive, this.value(node, Prop.drive, t));
        acc.lowpass = Math.min(acc.lowpass, this.value(node, Prop.lowpass, t));
        acc.highpass = Math.max(acc.highpass, this.value(node, Prop.highpass, t));
        acc.chorus = Math.max(acc.chorus, this.value(node, Prop.chorus, t));
        acc.width *= this.value(node, Prop.width, t);
        let instrument = node.instrument;
        if (instrument == null) {
            for (let i = 0; i < node.children.length; i++) this.flatten(node.children[i], acc, t);
            return;
        }
        let strip = instrument.strip;
        if (strip != null) {
            strip.setField(Mix.volume, Math.min(2, acc.gain));
            strip.setField(Mix.pan, Math.min(1, Math.max(-1, acc.pan)));
            strip.setField(Mix.reverb, Math.min(1, acc.reverb));
            strip.setField(Mix.delay, Math.min(1, acc.delay));
            strip.setField(Mix.drive, acc.drive);
            strip.setField(Mix.lowpass, acc.lowpass);
            strip.setField(Mix.highpass, acc.highpass);
            strip.setField(Mix.chorus, acc.chorus);
            strip.setField(Mix.width, Math.min(2, acc.width));
            strip.mute = acc.mute;
        }
        let controls = instrument.controls;
        for (let i = 0; i < controls.length && i < node.controlBase.length; i++) {
            let v = controls[i].clamp(this.value(node, Prop.control + i, t));
            if (controls[i].value != v) instrument.setControl(controls[i], v);
        }
    }
}
