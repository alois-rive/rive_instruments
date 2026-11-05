// The compose model: Rive's scene model, producing sound instead of
// visuals.
//
//   Rive                      here
//   ----                      ----
//   node tree                 Mix nodes holding Mix nodes and Instrument nodes
//   node properties           mix properties (volume, pan, sends, filters...)
//                             and an instrument's sound controls
//   timeline animations       keyframed properties plus note tracks
//   view model                number, boolean and trigger properties
//   data binding              a node property follows a view model property
//   state machine             layers of animation states, transitions with
//                             conditions on the view model
//
//   let scene = new Scene(studio);
//   let rhythm = scene.root.addMix("Rhythm");
//   let kit = new DrumKit();
//   let drums = rhythm.addInstrument(kit);
//   let groove = scene.addAnimation("Groove", 2);      // two bars
//   groove.write(drums);                               // the kit now writes into it
//   kit.groove(Groove.funk, 2);
//   groove.key(rhythm, Prop.lowpass, 0, 600);          // automation
//   groove.key(rhythm, Prop.lowpass, 8, 20000);
//   scene.done();
//
//   let energy = scene.viewModel.number("energy", 0);
//   scene.bind(rhythm, Prop.reverb, energy);
//   let layer = scene.machine.layers[0];
//   let intro = layer.addState(scene.animations.indexOf(introAnim));
//   ...
//   player.play();                                     // compose/player.as

import { Instrument } from "../instruments/instrument";
import { Event, Score } from "../studio/score";
import { Studio } from "../studio/studio";
import { Mix } from "../engine/protocol";
import { Meter, Tempo } from "../music/time";

// Node property keys: the mix fields (every node has them), then an
// instrument node's controls from `Prop.control`.
export namespace Prop {
    export const volume: i32 = Mix.volume;
    export const pan: i32 = Mix.pan;
    export const reverb: i32 = Mix.reverb;
    export const delay: i32 = Mix.delay;
    export const mute: i32 = Mix.mute;
    export const drive: i32 = Mix.drive;
    export const lowpass: i32 = Mix.lowpass;
    export const highpass: i32 = Mix.highpass;
    export const chorus: i32 = Mix.chorus;
    export const width: i32 = Mix.width;
    // An instrument control: Prop.control + its index in `controls`.
    export const control: i32 = 100;
}

const MIX_PROP_NAMES: StaticArray<string> = [
    "Volume", "Pan", "Reverb", "Delay", "Mute", "Drive", "Low-pass", "High-pass", "Chorus", "Width",
];
const MIX_PROP_MIN: StaticArray<f64> = [0, -1, 0, 0, 0, 0, 150, 20, 0, 0];
const MIX_PROP_MAX: StaticArray<f64> = [1.5, 1, 1, 1, 1, 1, 20000, 4000, 1, 2];
// A mix node is neutral by default: it changes nothing until moved.
const MIX_NODE_DEFAULTS: StaticArray<f64> = [1, 0, 0, 0, 0, 0, 20000, 20, 0, 1];
const INSTRUMENT_NODE_DEFAULTS: StaticArray<f64> = [0.8, 0, 0.15, 0, 0, 0, 20000, 20, 0, 1];

export function mixPropCount(): i32 {
    return Mix.count;
}

export enum NodeKind {
    mix,
    instrument,
}

// What an instrument node plays when auditioned or when a note is added on
// the timeline.
export class NoteSpec {
    midi: f64 = 60;
    // -1 plays a single note, otherwise a ChordQuality.
    chord: i32 = -1;
    length: f64 = 1;
    velocity: f64 = 0.7;
    // Drum piece, for drum nodes.
    piece: i32 = 0;
}

export class Binding {
    property: i32;
    // Index into the scene's view model.
    source: i32;

    constructor(property: i32, source: i32) {
        this.property = property;
        this.source = source;
    }
}

export class SceneNode {
    id: i32;
    name: string;
    kind: NodeKind;
    parent: SceneNode? = null;
    children: Array<SceneNode> = new Array<SceneNode>();
    scene: Scene;
    expanded: bool = true;
    // Base values of the mix properties.
    mix: StaticArray<f64> = new StaticArray<f64>(Mix.count);
    // Instrument nodes: the instrument and its controls' base values.
    instrument: Instrument? = null;
    instrumentType: i32 = -1;
    controlBase: Array<f64> = new Array<f64>();
    note: NoteSpec = new NoteSpec();
    bindings: Array<Binding> = new Array<Binding>();

    constructor(scene: Scene, kind: NodeKind, name: string) {
        this.scene = scene;
        this.kind = kind;
        this.name = name;
        this.id = scene.nextId++;
        let defaults = kind == NodeKind.mix ? MIX_NODE_DEFAULTS : INSTRUMENT_NODE_DEFAULTS;
        for (let i = 0; i < Mix.count; i++) this.mix[i] = defaults[i];
    }

    get isMix(): bool {
        return this.kind == NodeKind.mix;
    }

    get depth(): i32 {
        let d = 0;
        let p = this.parent;
        while (p != null) {
            d++;
            p = p.parent;
        }
        return d;
    }

    addMix(name: string = ""): SceneNode {
        if (!this.isMix) throw new Error("only mix nodes have children");
        let node = new SceneNode(this.scene, NodeKind.mix, name.length > 0 ? name : this.scene.uniqueName("Mix"));
        node.parent = this;
        this.children.push(node);
        return node;
    }

    // Adds an instrument under this mix node, on its own studio channel.
    addInstrument(instrument: Instrument, name: string = "", type: i32 = -1): SceneNode {
        if (!this.isMix) throw new Error("only mix nodes have children");
        let node = new SceneNode(this.scene, NodeKind.instrument,
                                 name.length > 0 ? name : this.scene.uniqueName(instrument.name));
        node.parent = this;
        node.instrument = instrument;
        node.instrumentType = type;
        this.scene.studio.add(instrument);
        node.captureControls();
        if (instrument.family == "Drums") node.note.piece = 0;
        else if (instrument.family == "Bass") node.note.midi = 36;
        this.children.push(node);
        return node;
    }

    // Copies the instrument's control values as this node's base values
    // (after a preset was applied, say).
    captureControls(): void {
        let instrument = this.instrument;
        this.controlBase = new Array<f64>();
        if (instrument == null) return;
        for (let i = 0; i < instrument.controls.length; i++) {
            this.controlBase.push(instrument.controls[i].value);
        }
    }

    // Swaps the instrument for another one, keeping the node's mix values.
    replaceInstrument(instrument: Instrument, type: i32): void {
        let old = this.instrument;
        if (old != null) this.scene.studio.remove(old);
        this.instrument = instrument;
        this.instrumentType = type;
        this.scene.studio.add(instrument);
        this.captureControls();
        // Control tracks and bindings no longer point at the same controls.
        this.scene.forgetControls(this);
    }

    // Removes this node and everything under it.
    remove(): void {
        let parent = this.parent;
        if (parent == null) return;
        let all = new Array<SceneNode>();
        this.collect(all);
        for (let i = 0; i < all.length; i++) {
            let instrument = all[i].instrument;
            if (instrument != null) this.scene.studio.remove(instrument);
            this.scene.forgetNode(all[i]);
        }
        let index = parent.children.indexOf(this);
        if (index >= 0) parent.children.splice(index, 1);
        this.parent = null;
    }

    // This node and its descendants, depth first.
    collect(out: Array<SceneNode>): void {
        out.push(this);
        for (let i = 0; i < this.children.length; i++) this.children[i].collect(out);
    }

    // --- Properties ------------------------------------------------------

    // Every property key of this node, mix fields first.
    properties(): Array<i32> {
        let out = new Array<i32>();
        for (let i = 0; i < Mix.count; i++) out.push(i);
        let instrument = this.instrument;
        if (instrument != null) {
            for (let i = 0; i < instrument.controls.length; i++) out.push(Prop.control + i);
        }
        return out;
    }

    hasProperty(key: i32): bool {
        if (key >= 0 && key < Mix.count) return true;
        return key >= Prop.control && key - Prop.control < this.controlBase.length;
    }

    propertyName(key: i32): string {
        if (key < Prop.control) return MIX_PROP_NAMES[key];
        return this.instrument!.controls[key - Prop.control].name;
    }

    propertyMin(key: i32): f64 {
        if (key < Prop.control) return MIX_PROP_MIN[key];
        return this.instrument!.controls[key - Prop.control].min;
    }

    propertyMax(key: i32): f64 {
        if (key < Prop.control) return MIX_PROP_MAX[key];
        return this.instrument!.controls[key - Prop.control].max;
    }

    // On/off properties (mute, choice controls with two options).
    isToggle(key: i32): bool {
        return key == Prop.mute;
    }

    // Choice controls step through named options.
    propertyOptions(key: i32): Array<string>? {
        if (key < Prop.control) return null;
        return this.instrument!.controls[key - Prop.control].options;
    }

    base(key: i32): f64 {
        if (key < Prop.control) return this.mix[key];
        return this.controlBase[key - Prop.control];
    }

    setBase(key: i32, value: f64): void {
        let v = Math.min(Math.max(value, this.propertyMin(key)), this.propertyMax(key));
        if (key < Prop.control) {
            this.mix[key] = v;
        } else {
            let control = this.instrument!.controls[key - Prop.control];
            this.controlBase[key - Prop.control] = control.clamp(v);
        }
    }

    binding(key: i32): Binding? {
        for (let i = 0; i < this.bindings.length; i++) {
            if (this.bindings[i].property == key) return this.bindings[i];
        }
        return null;
    }

    // Binds a property to a view model property (-1 unbinds).
    bind(key: i32, source: i32): void {
        for (let i = 0; i < this.bindings.length; i++) {
            if (this.bindings[i].property == key) {
                this.bindings.splice(i, 1);
                break;
            }
        }
        if (source >= 0) this.bindings.push(new Binding(key, source));
    }
}

// --- Animations ------------------------------------------------------------

export enum Interp {
    hold,
    linear,
    smooth,
}

export class Keyframe {
    beat: f64;
    value: f64;
    // How the value travels to the next keyframe.
    interp: Interp = Interp.linear;

    constructor(beat: f64, value: f64, interp: Interp) {
        this.beat = beat;
        this.value = value;
        this.interp = interp;
    }
}

// One property of one node, keyed along an animation.
export class PropertyTrack {
    node: SceneNode;
    property: i32;
    keys: Array<Keyframe> = new Array<Keyframe>();

    constructor(node: SceneNode, property: i32) {
        this.node = node;
        this.property = property;
    }

    // Sets (or moves the value of) the keyframe at `beat`.
    setKey(beat: f64, value: f64, interp: Interp = Interp.linear): Keyframe {
        for (let i = 0; i < this.keys.length; i++) {
            if (Math.abs(this.keys[i].beat - beat) < 1e-6) {
                this.keys[i].value = value;
                return this.keys[i];
            }
        }
        let key = new Keyframe(beat, value, interp);
        this.keys.push(key);
        this.sort();
        return key;
    }

    removeKey(key: Keyframe): void {
        let index = this.keys.indexOf(key);
        if (index >= 0) this.keys.splice(index, 1);
    }

    sort(): void {
        this.keys.sort((a: Keyframe, b: Keyframe): i32 => a.beat < b.beat ? -1 : a.beat > b.beat ? 1 : 0);
    }

    // The value at a beat: held before the first key and after the last.
    valueAt(beat: f64): f64 {
        let keys = this.keys;
        if (keys.length == 0) return this.node.base(this.property);
        if (beat <= keys[0].beat) return keys[0].value;
        for (let i = 0; i < keys.length - 1; i++) {
            let a = keys[i];
            let b = keys[i + 1];
            if (beat < b.beat) {
                if (a.interp == Interp.hold || b.beat <= a.beat) return a.value;
                let t = (beat - a.beat) / (b.beat - a.beat);
                if (a.interp == Interp.smooth) t = t * t * (3 - 2 * t);
                return a.value + (b.value - a.value) * t;
            }
        }
        return keys[keys.length - 1].value;
    }
}

// The notes one instrument node plays in an animation. It is a `Score`, so
// every play function of the instrument can write into it (`Animation.write`).
export class NoteTrack extends Score {
    node: SceneNode;
    events: Array<Event> = new Array<Event>();

    constructor(node: SceneNode) {
        super();
        this.node = node;
    }

    override write(channel: i32, event: Event): i32 {
        this.events.push(event.clone());
        this.sort();
        return -1;
    }

    add(event: Event): void {
        this.events.push(event);
        this.sort();
    }

    remove(event: Event): void {
        let index = this.events.indexOf(event);
        if (index >= 0) this.events.splice(index, 1);
    }

    sort(): void {
        this.events.sort((a: Event, b: Event): i32 => a.beat < b.beat ? -1 : a.beat > b.beat ? 1 : 0);
    }
}

export class Animation {
    name: string;
    // Length in beats.
    length: f64;
    loop: bool = true;
    tracks: Array<PropertyTrack> = new Array<PropertyTrack>();
    notes: Array<NoteTrack> = new Array<NoteTrack>();
    scene: Scene;

    constructor(scene: Scene, name: string, length: f64) {
        this.scene = scene;
        this.name = name;
        this.length = length;
    }

    get bars(): f64 {
        return this.length / this.scene.meter.beatsPerBar;
    }

    set bars(count: f64) {
        this.length = Math.max(1, count) * this.scene.meter.beatsPerBar;
    }

    findTrack(node: SceneNode, property: i32): PropertyTrack? {
        for (let i = 0; i < this.tracks.length; i++) {
            let t = this.tracks[i];
            if (t.node == node && t.property == property) return t;
        }
        return null;
    }

    track(node: SceneNode, property: i32): PropertyTrack {
        let found = this.findTrack(node, property);
        if (found != null) return found;
        let track = new PropertyTrack(node, property);
        this.tracks.push(track);
        return track;
    }

    removeTrack(track: PropertyTrack): void {
        let index = this.tracks.indexOf(track);
        if (index >= 0) this.tracks.splice(index, 1);
    }

    // Keys a node property: key(rhythm, Prop.lowpass, 0, 600).
    key(node: SceneNode, property: i32, beat: f64, value: f64, interp: Interp = Interp.linear): Keyframe {
        if (!node.hasProperty(property)) throw new Error(node.name + " has no property " + property.toString());
        return this.track(node, property).setKey(beat, value, interp);
    }

    findNotes(node: SceneNode): NoteTrack? {
        for (let i = 0; i < this.notes.length; i++) {
            if (this.notes[i].node == node) return this.notes[i];
        }
        return null;
    }

    notesFor(node: SceneNode): NoteTrack {
        let found = this.findNotes(node);
        if (found != null) return found;
        let track = new NoteTrack(node);
        this.notes.push(track);
        return track;
    }

    // Points the node's instrument at its note track in this animation, at
    // `beat`: everything it plays until `Scene.done` lands here.
    write(node: SceneNode, beat: f64 = 0): NoteTrack {
        let instrument = node.instrument;
        if (instrument == null) throw new Error("only instrument nodes play notes");
        let track = this.notesFor(node);
        track.cursor = beat;
        instrument.score = track;
        this.scene.writing.push(instrument);
        return track;
    }
}

// --- View model ------------------------------------------------------------

export enum VmType {
    number,
    boolean,
    trigger,
}

export class VmProperty {
    name: string;
    type: VmType;
    // Numbers run 0..1; booleans are 0 or 1.
    value: f64 = 0;
    // A trigger fired since the state machine last looked.
    fired: bool = false;

    constructor(name: string, type: VmType, value: f64) {
        this.name = name;
        this.type = type;
        this.value = value;
    }
}

export class ViewModel {
    properties: Array<VmProperty> = new Array<VmProperty>();

    add(name: string, type: VmType, value: f64): i32 {
        this.properties.push(new VmProperty(name, type, value));
        return this.properties.length - 1;
    }

    number(name: string, value: f64 = 0): i32 {
        return this.add(name, VmType.number, value);
    }

    boolean(name: string, value: bool = false): i32 {
        return this.add(name, VmType.boolean, value ? 1 : 0);
    }

    trigger(name: string): i32 {
        return this.add(name, VmType.trigger, 0);
    }

    find(name: string): i32 {
        for (let i = 0; i < this.properties.length; i++) {
            if (this.properties[i].name == name) return i;
        }
        return -1;
    }

    set(index: i32, value: f64): void {
        let p = this.properties[index];
        p.value = p.type == VmType.boolean ? (value > 0.5 ? 1 : 0) : Math.min(1, Math.max(0, value));
    }

    fire(index: i32): void {
        this.properties[index].fired = true;
    }
}

// --- State machine ---------------------------------------------------------

export enum Op {
    equal,
    notEqual,
    greater,
    less,
    greaterOrEqual,
    lessOrEqual,
}

const OP_NAMES: StaticArray<string> = ["==", "!=", ">", "<", ">=", "<="];

export function opName(op: Op): string {
    return OP_NAMES[<i32>op];
}

export class Condition {
    property: i32;
    op: Op;
    value: f64;

    constructor(property: i32, op: Op, value: f64) {
        this.property = property;
        this.op = op;
        this.value = value;
    }

    test(vm: ViewModel): bool {
        if (this.property < 0 || this.property >= vm.properties.length) return false;
        let p = vm.properties[this.property];
        if (p.type == VmType.trigger) return p.fired;
        let v = p.value;
        let w = this.value;
        if (this.op == Op.equal) return Math.abs(v - w) < 1e-6;
        if (this.op == Op.notEqual) return Math.abs(v - w) >= 1e-6;
        if (this.op == Op.greater) return v > w;
        if (this.op == Op.less) return v < w;
        if (this.op == Op.greaterOrEqual) return v >= w;
        return v <= w;
    }
}

// Where a transition may land, so it stays in time with the music.
export enum Quantize {
    immediate,
    beat,
    bar,
    end,
}

const QUANTIZE_NAMES: StaticArray<string> = ["Immediately", "Next beat", "Next bar", "End of animation"];

export function quantizeName(q: Quantize): string {
    return QUANTIZE_NAMES[<i32>q];
}

// State indices of the special states: transitions from Any State leave
// whatever state the layer is in; a transition to Exit ends the layer.
export const ANY_STATE: i32 = -1;
export const EXIT_STATE: i32 = -2;

export class Transition {
    from: i32;
    to: i32;
    conditions: Array<Condition> = new Array<Condition>();
    quantize: Quantize = Quantize.bar;

    constructor(from: i32, to: i32) {
        this.from = from;
        this.to = to;
    }

    // Adds a condition and returns the transition, for chaining.
    when(property: i32, op: Op, value: f64 = 0): Transition {
        this.conditions.push(new Condition(property, op, value));
        return this;
    }

    at(quantize: Quantize): Transition {
        this.quantize = quantize;
        return this;
    }

    // True when every condition holds. A transition without conditions is
    // always open: it leaves at its quantize point (as Rive's exit time).
    passes(vm: ViewModel): bool {
        for (let i = 0; i < this.conditions.length; i++) {
            if (!this.conditions[i].test(vm)) return false;
        }
        return true;
    }
}

export class State {
    // Index into the scene's animations.
    animation: i32;
    x: f32;
    y: f32;

    constructor(animation: i32, x: f32, y: f32) {
        this.animation = animation;
        this.x = x;
        this.y = y;
    }
}

// One layer plays one animation at a time; layers play together.
export class Layer {
    name: string;
    states: Array<State> = new Array<State>();
    transitions: Array<Transition> = new Array<Transition>();
    // The state the layer starts in.
    entry: i32 = 0;

    constructor(name: string) {
        this.name = name;
    }

    addState(animation: i32, x: f32 = -1, y: f32 = -1): i32 {
        let n = this.states.length;
        let px = x >= 0 ? x : <f32>(180 + (n % 3) * 190);
        let py = y >= 0 ? y : <f32>(40 + (n / 3) * 90);
        this.states.push(new State(animation, px, py));
        return n;
    }

    removeState(index: i32): void {
        if (index < 0 || index >= this.states.length) return;
        this.states.splice(index, 1);
        let kept = new Array<Transition>();
        for (let i = 0; i < this.transitions.length; i++) {
            let t = this.transitions[i];
            if (t.from == index || t.to == index) continue;
            if (t.from > index) t.from--;
            if (t.to > index) t.to--;
            kept.push(t);
        }
        this.transitions = kept;
        if (this.entry == index) this.entry = 0;
        else if (this.entry > index) this.entry--;
    }

    // A transition from a state (or ANY_STATE) to a state.
    connect(from: i32, to: i32): Transition {
        let t = new Transition(from, to);
        this.transitions.push(t);
        return t;
    }

    removeTransition(t: Transition): void {
        let index = this.transitions.indexOf(t);
        if (index >= 0) this.transitions.splice(index, 1);
    }
}

export class StateMachine {
    name: string = "State Machine";
    layers: Array<Layer> = new Array<Layer>();

    constructor() {
        this.layers.push(new Layer("Layer 1"));
    }

    addLayer(name: string = ""): Layer {
        let layer = new Layer(name.length > 0 ? name : "Layer " + (this.layers.length + 1).toString());
        this.layers.push(layer);
        return layer;
    }
}

// --- The scene ---------------------------------------------------------------

export class Scene {
    studio: Studio;
    root: SceneNode;
    animations: Array<Animation> = new Array<Animation>();
    viewModel: ViewModel = new ViewModel();
    machine: StateMachine = new StateMachine();
    tempo: Tempo = new Tempo(110);
    meter: Meter = Meter.common;
    nextId: i32 = 1;
    // Instruments pointed at a note track until `done`.
    writing: Array<Instrument> = new Array<Instrument>();

    constructor(studio: Studio) {
        this.studio = studio;
        this.root = new SceneNode(this, NodeKind.mix, "Master");
    }

    // Every node, depth first from the root.
    nodes(): Array<SceneNode> {
        let out = new Array<SceneNode>();
        this.root.collect(out);
        return out;
    }

    instrumentNodes(): Array<SceneNode> {
        let all = this.nodes();
        let out = new Array<SceneNode>();
        for (let i = 0; i < all.length; i++) {
            if (!all[i].isMix) out.push(all[i]);
        }
        return out;
    }

    find(name: string): SceneNode? {
        let all = this.nodes();
        for (let i = 0; i < all.length; i++) {
            if (all[i].name == name) return all[i];
        }
        return null;
    }

    uniqueName(base: string): string {
        if (this.find(base) == null) return base;
        let n = 2;
        while (this.find(base + " " + n.toString()) != null) n++;
        return base + " " + n.toString();
    }

    addAnimation(name: string, bars: f64 = 2): Animation {
        let animation = new Animation(this, name, bars * this.meter.beatsPerBar);
        this.animations.push(animation);
        return animation;
    }

    animation(name: string): Animation? {
        for (let i = 0; i < this.animations.length; i++) {
            if (this.animations[i].name == name) return this.animations[i];
        }
        return null;
    }

    removeAnimation(index: i32): void {
        if (index < 0 || index >= this.animations.length) return;
        this.animations.splice(index, 1);
        for (let l = 0; l < this.machine.layers.length; l++) {
            let layer = this.machine.layers[l];
            for (let s = layer.states.length - 1; s >= 0; s--) {
                let state = layer.states[s];
                if (state.animation == index) layer.removeState(s);
                else if (state.animation > index) state.animation--;
            }
        }
    }

    // Binds a node property to a view model property.
    bind(node: SceneNode, property: i32, source: i32): void {
        node.bind(property, source);
    }

    // Hands every instrument written into an animation back to live play.
    done(): void {
        for (let i = 0; i < this.writing.length; i++) {
            let instrument = this.writing[i];
            instrument.score = instrument.live;
        }
        this.writing = new Array<Instrument>();
    }

    // Drops tracks of a removed node.
    forgetNode(node: SceneNode): void {
        for (let a = 0; a < this.animations.length; a++) {
            let animation = this.animations[a];
            let tracks = new Array<PropertyTrack>();
            for (let i = 0; i < animation.tracks.length; i++) {
                if (animation.tracks[i].node != node) tracks.push(animation.tracks[i]);
            }
            animation.tracks = tracks;
            let notes = new Array<NoteTrack>();
            for (let i = 0; i < animation.notes.length; i++) {
                if (animation.notes[i].node != node) notes.push(animation.notes[i]);
            }
            animation.notes = notes;
        }
    }

    // Drops control tracks and bindings of a node whose instrument changed.
    forgetControls(node: SceneNode): void {
        for (let a = 0; a < this.animations.length; a++) {
            let animation = this.animations[a];
            let tracks = new Array<PropertyTrack>();
            for (let i = 0; i < animation.tracks.length; i++) {
                let t = animation.tracks[i];
                if (t.node != node || t.property < Prop.control) tracks.push(t);
            }
            animation.tracks = tracks;
        }
        let kept = new Array<Binding>();
        for (let i = 0; i < node.bindings.length; i++) {
            if (node.bindings[i].property < Prop.control) kept.push(node.bindings[i]);
        }
        node.bindings = kept;
    }
}
