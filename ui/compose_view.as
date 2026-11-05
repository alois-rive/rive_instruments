// The Compose tab: Rive's editor, for sound.
//
//   left    Hierarchy (Mix and Instrument nodes), Animations (and the state
//           machine), View Model (live controls that drive it)
//   centre  toolbar (play, tempo, Timeline | State Machine), then the
//           timeline of the selected animation or the state machine graph
//   right   Inspector of the selection: node properties (key ◆, bind ⛓),
//           notes, keyframes, animations, states, transitions, view model
//
// Narrow windows stack the same panels in one scrolling column.

import { Color } from "rive/color";
import { Vector } from "rive/vector";
import { KeyboardEvent, TextInput } from "rive/events";
import { formatFixed } from "rive/format";
import { Painter, Region, Ink, GAP, familyColor } from "./painter";
import { QUALITIES, mixText, modelName, wrap } from "./instruments_view";
import { Studio } from "../studio/studio";
import { Event, EventKind } from "../studio/score";
import {
    Scene, SceneNode, Animation, PropertyTrack, NoteTrack, Keyframe, Interp, Prop, VmType, Layer,
    Transition, Op, Quantize, ANY_STATE, EXIT_STATE, opName, quantizeName, mixPropCount, Condition, Binding,
} from "../compose/scene";
import { Player } from "../compose/player";
import { createInstrument, instrumentTypeCount } from "../compose/kinds";
import { pieceName } from "../instruments/drums";
import { Chord, ChordQuality, qualitySuffix } from "../music/chord";
import { Note, pitchClassName } from "../music/pitch";
import { Piece } from "../engine/protocol";

const LENGTHS: StaticArray<f64> = [0.25, 0.5, 1, 2, 4];
const LENGTH_NAMES: StaticArray<string> = ["1/16", "1/8", "1/4", "1/2", "whole"];
const INTERP_NAMES: StaticArray<string> = ["Hold", "Linear", "Smooth"];
const STATE_W: f32 = 150;
const STATE_H: f32 = 44;
const ROW_H: f32 = 24;
const NOTES_H: f32 = 44;
const SNAP: f64 = 0.25;

// The Rive editor's colours for timelines and state machines.
namespace Rv {
    export const focus: Color = 0xFF33A7FF;
    export const selection: Color = 0xFF2475B2;
    export const track: Color = 0xFF181818;
    export const stateFill: Color = 0xFF282828;
    export const stateText: Color = 0xFFAAAAAA;
    export const specialFill: Color = 0xFF1D1D1D;
    export const entry: Color = 0xFF4CD3A0;
    export const any: Color = 0xFF2FBCE1;
    export const exit: Color = 0xFFFF5A5A;
    export const link: Color = 0xFF5A5A5A;
    export const progress: Color = 0x4057A5E0;
    export const stage: Color = 0xFF181818;
    export const keyOff: Color = 0xFF8C8C8C;
}

namespace Hit {
    export const node: i32 = 101;
    export const nodeToggle: i32 = 102;
    export const addMix: i32 = 103;
    export const addInstrument: i32 = 104;
    export const deleteNode: i32 = 105;
    export const anim: i32 = 110;
    export const addAnim: i32 = 111;
    export const machine: i32 = 113;
    export const vm: i32 = 120;
    export const vmSlider: i32 = 121;
    export const vmToggle: i32 = 122;
    export const vmFire: i32 = 123;
    export const addVm: i32 = 124;
    export const play: i32 = 130;
    export const stop: i32 = 131;
    export const tempo: i32 = 132;
    export const mode: i32 = 133;
    export const ruler: i32 = 140;
    export const propRow: i32 = 141;
    export const key: i32 = 142;
    export const notesRow: i32 = 143;
    export const note: i32 = 144;
    export const layerTab: i32 = 150;
    export const addLayer: i32 = 151;
    export const addState: i32 = 152;
    export const state: i32 = 153;
    export const transition: i32 = 154;
    export const anyBox: i32 = 156;
    export const exitBox: i32 = 157;
    export const name: i32 = 160;
    export const propSlider: i32 = 161;
    export const propKey: i32 = 162;
    export const propBind: i32 = 163;
    export const propToggle: i32 = 164;
    export const propStep: i32 = 165;
    export const instType: i32 = 166;
    export const preset: i32 = 167;
    export const notePitch: i32 = 168;
    export const noteOctave: i32 = 169;
    export const noteChord: i32 = 170;
    export const noteLength: i32 = 171;
    export const noteVelocity: i32 = 172;
    export const audition: i32 = 173;
    export const addNote: i32 = 174;
    export const animLength: i32 = 175;
    export const animLoop: i32 = 176;
    export const animDelete: i32 = 177;
    export const keyTime: i32 = 178;
    export const keyValue: i32 = 179;
    export const keyInterp: i32 = 180;
    export const keyDelete: i32 = 181;
    export const evPitch: i32 = 182;
    export const evStart: i32 = 183;
    export const evLength: i32 = 184;
    export const evVelocity: i32 = 185;
    export const evDelete: i32 = 186;
    export const stateAnim: i32 = 187;
    export const stateEntry: i32 = 188;
    export const stateConnect: i32 = 189;
    export const stateDelete: i32 = 190;
    export const transLand: i32 = 191;
    export const condProp: i32 = 192;
    export const condOp: i32 = 193;
    export const condValue: i32 = 194;
    export const condToggle: i32 = 195;
    export const condDelete: i32 = 196;
    export const addCond: i32 = 197;
    export const transDelete: i32 = 198;
    export const vmDelete: i32 = 199;
    export const vmValue: i32 = 200;
    export const layerDelete: i32 = 201;
    export const scrim: i32 = 202;
}

namespace Area {
    export const column: i32 = 20;
    export const hierarchy: i32 = 21;
    export const animations: i32 = 22;
    export const viewModel: i32 = 23;
    export const inspector: i32 = 24;
    export const timeline: i32 = 25;
}

// What the inspector shows.
namespace Sel {
    export const none: i32 = 0;
    export const node: i32 = 1;
    export const animation: i32 = 2;
    export const key: i32 = 3;
    export const note: i32 = 4;
    export const state: i32 = 5;
    export const transition: i32 = 6;
    export const vm: i32 = 7;
    export const machine: i32 = 8;
}

// What a name field edits.
namespace Edit {
    export const none: i32 = 0;
    export const node: i32 = 1;
    export const animation: i32 = 2;
    export const vm: i32 = 3;
    export const layer: i32 = 4;
}

// A row of the timeline.
class TimelineRow {
    kind: i32 = 0; // 0 node header, 1 notes, 2 property
    node: SceneNode;
    track: PropertyTrack? = null;
    notes: NoteTrack? = null;
    y: f32 = 0;
    h: f32 = ROW_H;
    // Pitch range of a notes row.
    low: f64 = 60;
    high: f64 = 72;

    constructor(kind: i32, node: SceneNode) {
        this.kind = kind;
        this.node = node;
    }
}

export class ComposeView {
    p: Painter;
    studio: Studio;
    scene: Scene;
    player: Player;
    selection: i32 = Sel.node;
    node: SceneNode;
    animation: i32 = 0;
    // 0 timeline, 1 state machine
    mode: i32 = 0;
    layer: i32 = 0;
    playhead: f64 = 0;
    selKey: Keyframe? = null;
    selTrack: PropertyTrack? = null;
    selEvent: Event? = null;
    selNotes: NoteTrack? = null;
    selState: i32 = -1;
    selTransition: Transition? = null;
    selVm: i32 = -1;
    connectFrom: i32 = -2;
    editKind: i32 = Edit.none;
    editBuffer: string = "";
    narrow: bool = false;
    // Geometry of the last timeline and graph, for drags.
    tlX: f32 = 0;
    tlW: f32 = 1;
    graphX: f32 = 0;
    graphY: f32 = 0;
    graphW: f32 = 1;
    graphH: f32 = 1;
    rows: Array<TimelineRow> = new Array<TimelineRow>();
    // Drag state.
    drag: i32 = 0;
    dragIndex: i32 = 0;
    dragX: f32 = 0;
    dragW: f32 = 1;
    dragOffsetX: f32 = 0;
    dragOffsetY: f32 = 0;
    pressX: f32 = 0;
    pressY: f32 = 0;
    levels: Map<i32, f64> = new Map<i32, f64>();

    constructor(painter: Painter, studio: Studio, scene: Scene) {
        this.p = painter;
        this.studio = studio;
        this.scene = scene;
        this.player = new Player(scene);
        this.node = scene.root;
    }

    advance(seconds: f64): void {
        this.player.scrubAnimation = this.mode == 0 ? this.animation : -1;
        this.player.scrubBeat = this.playhead;
        this.player.update();
        let nodes = this.scene.instrumentNodes();
        for (let i = 0; i < nodes.length; i++) {
            let instrument = nodes[i].instrument!;
            let id = nodes[i].id;
            let last = this.levels.has(id) ? this.levels.get(id) : 0;
            this.levels.set(id, Math.max(this.studio.level(instrument), last * Math.pow(0.02, seconds)));
        }
    }

    get currentAnimation(): Animation? {
        let a = this.animation;
        return a >= 0 && a < this.scene.animations.length ? this.scene.animations[a] : null;
    }

    // Where the timeline's playhead is: the player's while it plays.
    get beat(): f64 {
        if (this.player.playing) {
            let b = this.player.playhead(this.animation);
            if (b >= 0) return b;
        }
        return this.playhead;
    }

    level(node: SceneNode): f64 {
        if (!node.isMix) return this.levels.has(node.id) ? this.levels.get(node.id) : 0;
        let peak: f64 = 0;
        for (let i = 0; i < node.children.length; i++) peak = Math.max(peak, this.level(node.children[i]));
        return peak;
    }

    // --- Layout -----------------------------------------------------------------

    layout(x: f32, y: f32, w: f32, h: f32, narrow: bool): void {
        let p = this.p;
        this.narrow = narrow;
        let wide = w >= 1080 && !narrow;
        let pad: f32 = 10;
        if (wide) {
            let leftW: f32 = 250;
            let rightW: f32 = Mathf.min(320, Mathf.max(270, w * 0.22));
            let lx = x + pad;
            let cx = lx + leftW + pad;
            let rx = x + w - pad - rightW;
            let cw = rx - pad - cx;
            let avail = h - pad * 2;
            let hierarchyH = Mathf.floor(avail * 0.4);
            let animationsH = Mathf.floor(avail * 0.27);
            let vmH = avail - hierarchyH - animationsH - GAP * 2;
            let top = y + pad;
            this.scrolled(Area.hierarchy, lx, top, leftW, hierarchyH, "HIERARCHY", 0);
            top += hierarchyH + GAP;
            this.scrolled(Area.animations, lx, top, leftW, animationsH, "ANIMATIONS", 1);
            top += animationsH + GAP;
            this.scrolled(Area.viewModel, lx, top, leftW, vmH, "VIEW MODEL", 2);
            this.drawToolbar(cx, y + pad, cw);
            this.drawEditor(cx, y + pad + 52, cw, h - pad * 2 - 52);
            this.scrolled(Area.inspector, rx, y + pad, rightW, h - pad * 2, "INSPECTOR", 3);
        } else {
            // One column; the editor keeps a usable height.
            let cw = w - pad * 2;
            let scroll = p.scrollArea(Area.column, x, y, w, h);
            let top = y + pad - scroll;
            let start = top;
            this.drawToolbar(x + pad, top, cw);
            top += 52;
            let editorH = Mathf.max(300, Mathf.min(420, h * 0.5));
            this.drawEditor(x + pad, top, cw, editorH);
            top += editorH + GAP;
            top += this.stacked(x + pad, top, cw, "INSPECTOR", 3) + GAP;
            top += this.stacked(x + pad, top, cw, "HIERARCHY", 0) + GAP;
            top += this.stacked(x + pad, top, cw, "ANIMATIONS", 1) + GAP;
            top += this.stacked(x + pad, top, cw, "VIEW MODEL", 2) + pad;
            p.extent(Area.column, top - start, h);
        }
    }

    // A panel whose content scrolls inside its rectangle.
    scrolled(area: i32, x: f32, y: f32, w: f32, h: f32, title: string, which: i32): void {
        let p = this.p;
        let top = p.panel(x, y, w, h, title);
        this.panelButtons(which, x, y, w);
        let viewH = y + h - top - 6;
        let scroll = p.scrollArea(area, x, top, w, viewH);
        let mark = p.regions.length;
        p.clip(x, top, w, viewH);
        let content = this.panelContent(which, x, top - scroll, w);
        p.unclip();
        p.extent(area, content, viewH);
        this.dropClipped(mark, top, viewH);
    }

    // A panel as tall as its content; returns its height.
    stacked(x: f32, y: f32, w: f32, title: string, which: i32): f32 {
        let p = this.p;
        // Measure, then draw the panel behind and the content on top.
        let renderer = p.renderer;
        p.renderer = null;
        let mark = p.regions.length;
        let content = this.panelContent(which, x, y + 32, w);
        p.regions.splice(mark, p.regions.length - mark);
        p.renderer = renderer;
        let h = 32 + content + 8;
        p.panel(x, y, w, h, title);
        this.panelButtons(which, x, y, w);
        this.panelContent(which, x, y + 32, w);
        return h;
    }

    // Rows a panel scrolled out of its clip (regions added since `mark`)
    // must not catch clicks.
    dropClipped(mark: i32, y: f32, h: f32): void {
        let regions = this.p.regions;
        let kept = new Array<Region>();
        for (let i = 0; i < regions.length; i++) {
            let r = regions[i];
            if (i >= mark && !(r.y + r.h > y && r.y < y + h)) continue;
            kept.push(r);
        }
        this.p.regions = kept;
    }

    panelButtons(which: i32, x: f32, y: f32, w: f32): void {
        let p = this.p;
        if (which == 0) {
            p.button(x + w - 128, y + 5, 46, 22, "+ Mix", Hit.addMix, 0);
            p.button(x + w - 78, y + 5, 46, 22, "+ Inst", Hit.addInstrument, 0);
            p.button(x + w - 28, y + 5, 22, 22, "×", Hit.deleteNode, 0);
        } else if (which == 1) {
            p.button(x + w - 28, y + 5, 22, 22, "+", Hit.addAnim, 0);
        } else if (which == 2) {
            for (let i = 0; i < 3; i++) {
                let bx = x + w - 140 + <f32>i * 46;
                p.button(bx, y + 5, 42, 22, "+", Hit.addVm, i);
                p.typeIcon(i, bx + 24, y + 11, Ink.amber);
            }
        }
    }

    panelContent(which: i32, x: f32, y: f32, w: f32): f32 {
        if (which == 0) return this.drawHierarchy(x, y, w);
        if (which == 1) return this.drawAnimations(x, y, w);
        if (which == 2) return this.drawViewModel(x, y, w);
        return this.drawInspector(x + 14, y, w - 28);
    }

    // --- Hierarchy ----------------------------------------------------------------

    drawHierarchy(x: f32, y: f32, w: f32): f32 {
        let top = y;
        let nodes = this.visibleNodes();
        for (let i = 0; i < nodes.length; i++) {
            let node = nodes[i];
            this.drawNodeRow(node, x + 6, y, w - 12);
            y += 24;
        }
        return y - top + 4;
    }

    visibleNodes(): Array<SceneNode> {
        let out = new Array<SceneNode>();
        this.visit(this.scene.root, out);
        return out;
    }

    visit(node: SceneNode, out: Array<SceneNode>): void {
        out.push(node);
        if (!node.expanded) return;
        for (let i = 0; i < node.children.length; i++) this.visit(node.children[i], out);
    }

    drawNodeRow(node: SceneNode, x: f32, y: f32, w: f32): void {
        let p = this.p;
        let selected = node == this.node && this.selection == Sel.node;
        let focused = node == this.node;
        if (selected) p.box(x, y, w, 22, 5, Ink.accent);
        else if (focused) p.box(x, y, w, 22, 5, Ink.panel2);
        let indent = x + 6 + <f32>node.depth * 14;
        if (node.isMix && node.children.length > 0) {
            p.chevron(indent, y + 7, node.expanded, selected ? Ink.bg : Ink.muted);
            p.region(indent - 4, y, 16, 22, Hit.nodeToggle, node.id);
        }
        let iconX = indent + 14;
        let ink = selected ? Ink.bg : Ink.text;
        if (node.isMix) {
            for (let b = 0; b < 3; b++) p.box(iconX + <f32>b * 4, y + 13 - <f32>(b % 2) * 4, 2.5, 4 + <f32>(b % 2) * 4, 1, selected ? Ink.bg : Ink.accent);
        } else {
            p.circle(iconX + 5, y + 11, 4, familyColor(node.instrument!.family));
        }
        p.label(node.name, iconX + 18, y + 3, 13, ink);
        let level = <f32>Math.min(1, this.level(node) * 2.5);
        p.box(x + w - 46, y + 9, 36, 4, 2, selected ? 0x40000000 : Ink.line);
        p.box(x + w - 46, y + 9, 36 * level, 4, 2, level > 0.9 ? Ink.hot : Ink.mint);
        p.region(x, y, w, 22, Hit.node, node.id);
    }

    findNode(id: i32): SceneNode? {
        let all = this.scene.nodes();
        for (let i = 0; i < all.length; i++) {
            if (all[i].id == id) return all[i];
        }
        return null;
    }

    // --- Animations -----------------------------------------------------------------

    drawAnimations(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let top = y;
        let animations = this.scene.animations;
        for (let i = 0; i < animations.length; i++) {
            let a = animations[i];
            let selected = i == this.animation && this.mode == 0;
            if (selected) p.box(x + 6, y, w - 12, 22, 5, this.selection == Sel.animation ? Ink.accent : Ink.panel2);
            let ink = selected && this.selection == Sel.animation ? Ink.bg : Ink.text;
            let playing = this.player.playhead(i) >= 0;
            p.label(playing ? "▶" : "◆", x + 14, y + 4, 11, playing ? Ink.mint : (selected ? ink : Ink.faint));
            p.label(a.name, x + 32, y + 3, 13, ink);
            p.label(formatFixed(a.bars, 0) + (a.bars == 1 ? " bar" : " bars") + (a.loop ? "" : " · once"),
                    x + w - 16, y + 5, 10, selected && this.selection == Sel.animation ? Ink.bg : Ink.faint, 2, true);
            p.region(x + 6, y, w - 12, 22, Hit.anim, i);
            y += 24;
        }
        y += 6;
        let machineSelected = this.mode == 1;
        if (machineSelected) p.box(x + 6, y, w - 12, 22, 5, this.selection == Sel.machine ? Ink.accent : Ink.panel2);
        let ink = machineSelected && this.selection == Sel.machine ? Ink.bg : Ink.text;
        p.graphIcon(x + 12, y + 6, machineSelected && this.selection == Sel.machine ? ink : Ink.amber);
        p.label(this.scene.machine.name, x + 32, y + 3, 13, ink);
        p.label(this.scene.machine.layers.length.toString() + " layers", x + w - 16, y + 5, 10, Ink.faint, 2, true);
        p.region(x + 6, y, w - 12, 22, Hit.machine, 0);
        y += 26;
        return y - top;
    }

    // --- View model -------------------------------------------------------------------

    drawViewModel(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let top = y;
        let props = this.scene.viewModel.properties;
        if (props.length == 0) {
            p.label("Add numbers, booleans and triggers to drive the state machine.", x + 14, y + 4, 11, Ink.faint);
            return 26;
        }
        for (let i = 0; i < props.length; i++) {
            let prop = props[i];
            let selected = this.selection == Sel.vm && this.selVm == i;
            if (selected) p.box(x + 6, y, w - 12, 30, 5, Ink.panel2);
            p.typeIcon(<i32>prop.type, x + 14, y + 10, Ink.amber);
            p.label(prop.name, x + 32, y + 7, 13, Ink.text);
            p.region(x + 6, y, w * 0.45, 30, Hit.vm, i);
            let cx = x + w * 0.48;
            let cw = w - (cx - x) - 16;
            if (prop.type == VmType.number) {
                p.box(cx, y + 13, cw, 5, 2.5, Ink.line);
                p.box(cx, y + 13, cw * <f32>prop.value, 5, 2.5, Ink.amber);
                p.circle(cx + cw * <f32>prop.value, y + 15.5, 6, Ink.text);
                p.label(formatFixed(prop.value, 2), cx + cw, y + 0, 9, Ink.faint, 2, true);
                p.region(cx - 6, y, cw + 12, 30, Hit.vmSlider, i);
            } else if (prop.type == VmType.boolean) {
                p.toggle(cx + cw - 34, y + 6, prop.value > 0.5, Hit.vmToggle, i, Ink.amber);
            } else {
                p.button(cx + cw - 58, y + 4, 58, 22, "Fire", Hit.vmFire, i, false);
            }
            y += 32;
        }
        return y - top + 4;
    }

    // --- Toolbar --------------------------------------------------------------------------

    drawToolbar(x: f32, y: f32, w: f32): void {
        let p = this.p;
        p.box(x, y, w, 44, 10, Ink.panel);
        let playing = this.player.playing;
        let machineMode = this.mode == 1;
        p.button(x + 8, y + 7, 84, 30, playing ? "■ Stop" : "▶ Play", playing ? Hit.stop : Hit.play, 0, playing, Ink.mint);
        let status: string;
        if (playing && !this.player.previewing) {
            status = "";
            let layers = this.scene.machine.layers;
            for (let i = 0; i < layers.length; i++) {
                let s = this.player.currentState(i);
                if (s < 0) continue;
                let a = this.scene.animations[layers[i].states[s].animation];
                if (status.length > 0) status += "   ";
                status += layers[i].name + ": " + a.name;
            }
        } else if (playing) {
            let a = this.currentAnimation;
            status = "Looping " + (a != null ? a.name : "");
        } else {
            status = machineMode ? "Play runs the state machine" : "Play loops the animation";
        }
        let toolsW: f32 = w >= 700 ? 330 : 0;
        p.label(status, x + 104, y + 15, 12, playing ? Ink.text : Ink.muted, 0, false);
        if (toolsW > 0) {
            let tx = x + w - toolsW;
            p.stepper(tx, y + 7, 120, 30, formatFixed(this.scene.tempo.bpm, 0) + " bpm", Hit.tempo, 0);
            p.button(tx + 128, y + 7, 92, 30, "Timeline", Hit.mode, 0, !machineMode);
            p.button(tx + 226, y + 7, 100, 30, "State Machine", Hit.mode, 1, machineMode, Ink.amber);
        } else {
            p.button(x + w - 92, y + 7, 84, 30, machineMode ? "Graph" : "Timeline", Hit.mode, machineMode ? 0 : 1, false);
        }
    }

    drawEditor(x: f32, y: f32, w: f32, h: f32): void {
        if (this.mode == 1) this.drawGraph(x, y, w, h);
        else this.drawTimeline(x, y, w, h);
    }

    // --- Timeline ------------------------------------------------------------------------------

    buildRows(animation: Animation): void {
        let rows = new Array<TimelineRow>();
        let nodes = this.scene.nodes();
        for (let i = 0; i < nodes.length; i++) {
            let node = nodes[i];
            let notes = animation.findNotes(node);
            let tracks = new Array<PropertyTrack>();
            for (let t = 0; t < animation.tracks.length; t++) {
                if (animation.tracks[t].node == node) tracks.push(animation.tracks[t]);
            }
            let focused = node == this.node;
            let hasNotes = notes != null && notes.events.length > 0;
            if (!focused && !hasNotes && tracks.length == 0) continue;
            rows.push(new TimelineRow(0, node));
            if (!node.isMix && (hasNotes || focused)) {
                let row = new TimelineRow(1, node);
                row.notes = notes;
                row.h = NOTES_H;
                if (notes != null && notes.events.length > 0) {
                    let low: f64 = 999;
                    let high: f64 = -999;
                    for (let e = 0; e < notes.events.length; e++) {
                        let v = noteY(notes.events[e]);
                        low = Math.min(low, v);
                        high = Math.max(high, v);
                    }
                    row.low = low;
                    row.high = Math.max(high, low + 4);
                }
                rows.push(row);
            }
            for (let t = 0; t < tracks.length; t++) {
                let row = new TimelineRow(2, node);
                row.track = tracks[t];
                rows.push(row);
            }
        }
        this.rows = rows;
    }

    drawTimeline(x: f32, y: f32, w: f32, h: f32): void {
        let p = this.p;
        p.box(x, y, w, h, 10, Ink.panel);
        let animation = this.currentAnimation;
        if (animation == null) {
            p.label("Add an animation in the Animations panel.", x + 16, y + 16, 13, Ink.muted);
            return;
        }
        let labelW: f32 = w >= 560 ? 170 : 110;
        let tx = x + labelW;
        let tw = w - labelW - 14;
        this.tlX = tx;
        this.tlW = tw;
        let length = animation.length;
        let bar = this.scene.meter.beatsPerBar;
        // Ruler.
        p.label(animation.name.toUpperCase(), x + 14, y + 10, 10, Ink.faint, 0, true);
        p.box(tx, y + 6, tw, 22, 4, Ink.panel2);
        for (let b = 0; b <= <i32>length; b++) {
            let bx = tx + tw * <f32>(<f64>b / length);
            let isBar = b % <i32>bar == 0;
            p.box(bx, y + (isBar ? 14 : 20), 1, isBar ? 14 : 8, 0, isBar ? Ink.muted : Ink.faint);
            if (isBar && b < <i32>length) p.label((b / <i32>bar + 1).toString(), bx + 4, y + 8, 10, Ink.muted, 0, true);
        }
        p.region(tx - 6, y + 4, tw + 12, 26, Hit.ruler, 0);
        // Rows.
        this.buildRows(animation);
        let rowsTop = y + 36;
        let viewH = y + h - rowsTop - 8;
        let scroll = p.scrollArea(Area.timeline, x, rowsTop, w, viewH);
        p.clip(x, rowsTop, w, viewH);
        let ry = rowsTop - scroll;
        for (let r = 0; r < this.rows.length; r++) {
            let row = this.rows[r];
            row.y = ry;
            this.drawRow(row, r, x, tx, tw, length, animation);
            ry += row.h + 2;
        }
        // Grid lines and the playhead over the rows.
        for (let b = 0; b <= <i32>length; b += <i32>bar) {
            let bx = tx + tw * <f32>(<f64>b / length);
            p.box(bx, rowsTop, 1, viewH, 0, 0x30FFFFFF);
        }
        p.unclip();
        p.extent(Area.timeline, ry + scroll - rowsTop, viewH);
        let kept = new Array<Region>();
        for (let i = 0; i < p.regions.length; i++) {
            let rg = p.regions[i];
            let inRows = rg.kind == Hit.propRow || rg.kind == Hit.key || rg.kind == Hit.notesRow || rg.kind == Hit.note || rg.kind == Hit.node;
            if (inRows && rg.y >= rowsTop - 1 && (rg.y + rg.h < rowsTop || rg.y > rowsTop + viewH)) continue;
            kept.push(rg);
        }
        p.regions = kept;
        let beat = this.beat;
        let px = tx + tw * <f32>(beat / length);
        p.box(px - 1, y + 6, 2, h - 14, 1, Rv.selection);
        p.circle(px, y + 10, 5, Rv.selection);
        if (this.rows.length <= 1) {
            p.paragraph("Select a node and key its properties with ◆ in the inspector, or click its Notes row to add notes.",
                        tx, rowsTop + 80, tw, 12, Ink.faint);
        }
    }

    drawRow(row: TimelineRow, index: i32, x: f32, tx: f32, tw: f32, length: f64, animation: Animation): void {
        let p = this.p;
        let y = row.y;
        if (row.kind == 0) {
            let tint = row.node.isMix ? Ink.accent : familyColor(row.node.instrument!.family);
            p.box(x + 10, y + 8, 6, 6, 3, tint);
            p.label(row.node.name, x + 22, y + 4, 12, row.node == this.node ? Ink.text : Ink.muted);
            p.region(x, y, tx - x, row.h, Hit.node, row.node.id);
            return;
        }
        p.box(tx, y, tw, row.h, 3, Rv.track);
        if (row.kind == 1) {
            p.label("Notes", x + 34, y + row.h * 0.5 - 8, 12, Ink.muted);
            p.region(tx, y, tw, row.h, Hit.notesRow, index);
            let notes = row.notes;
            if (notes == null) return;
            let tint = familyColor(row.node.instrument!.family);
            let drums = row.node.instrument!.family == "Drums";
            for (let e = 0; e < notes.events.length; e++) {
                let event = notes.events[e];
                if (event.kind != EventKind.note) continue;
                let ex = tx + tw * <f32>(event.beat / length);
                // Drum hits are instants: short ticks rather than bars.
                let ew = drums ? <f32>4 : Mathf.max(3, tw * <f32>(Math.min(event.length, length - event.beat) / length));
                let span = row.high - row.low;
                let fy = <f32>((noteY(event) - row.low) / (span > 0 ? span : 1));
                let ny = y + row.h - 6 - fy * (row.h - 12);
                let selected = event == this.selEvent;
                p.box(ex, ny - 3, ew, 6, 3, selected ? Ink.text : tint);
                p.region(ex - 2, ny - 6, ew + 4, 12, Hit.note, index, e);
            }
            return;
        }
        let track = row.track!;
        let node = row.node;
        let bound = node.binding(track.property) != null;
        p.label(node.propertyName(track.property), x + 34, y + 5, 12, Ink.muted);
        if (bound) p.link(tx - 22, y + 7, Ink.amber);
        p.region(tx, y, tw, row.h, Hit.propRow, index);
        let lo = node.propertyMin(track.property);
        let hi = node.propertyMax(track.property);
        let log = track.property == Prop.lowpass || track.property == Prop.highpass;
        // The automation curve.
        let steps = 48;
        let last = Vector.xy(0, 0);
        for (let s = 0; s <= steps; s++) {
            let b = length * <f64>s / <f64>steps;
            let v = track.valueAt(b);
            let t = log ? Math.log(v / lo) / Math.log(hi / lo) : (v - lo) / (hi - lo);
            let px = tx + tw * <f32>(b / length);
            let py = y + row.h - 4 - <f32>Math.min(1, Math.max(0, t)) * (row.h - 8);
            if (s > 0) p.line(last.x, last.y, px, py, 0x6633A7FF, 1.5);
            last = Vector.xy(px, py);
        }
        for (let k = 0; k < track.keys.length; k++) {
            let key = track.keys[k];
            let kx = tx + tw * <f32>(key.beat / length);
            let selected = key == this.selKey;
            this.keyMarker(kx, y + row.h * 0.5, key.interp, selected ? 0xFFFFFFFF : Rv.focus);
            p.region(kx - 8, y, 16, row.h, Hit.key, index, k);
        }
    }

    // Keyframes show their interpolation, as in the editor: linear is a
    // diamond, smooth a circle, hold a square.
    keyMarker(x: f32, y: f32, interp: Interp, color: Color): void {
        let p = this.p;
        if (interp == Interp.linear) p.diamond(x, y, 6, color);
        else if (interp == Interp.smooth) p.circle(x, y, 4.5, color);
        else p.box(x - 4, y - 4, 8, 8, 1, color);
    }

    beatAt(px: f32, snap: bool = true): f64 {
        let animation = this.currentAnimation;
        if (animation == null) return 0;
        let b = <f64>((px - this.tlX) / this.tlW) * animation.length;
        b = Math.max(0, Math.min(animation.length - (snap ? SNAP : 0), b));
        return snap ? Math.round(b / SNAP) * SNAP : b;
    }

    // --- State machine graph ---------------------------------------------------------------------

    drawGraph(x: f32, y: f32, w: f32, h: f32): void {
        let p = this.p;
        p.box(x, y, w, h, 10, Ink.panel);
        let machine = this.scene.machine;
        this.layer = min<i32>(this.layer, machine.layers.length - 1);
        let layer = machine.layers[this.layer];
        // Layer tabs.
        let tx = x + 10;
        for (let i = 0; i < machine.layers.length; i++) {
            let name = machine.layers[i].name;
            let tw = p.textWidth(name, 12) + 28;
            p.button(tx, y + 8, tw, 26, name, Hit.layerTab, i, i == this.layer, Ink.amber);
            tx += tw + 6;
        }
        p.button(tx, y + 8, 30, 26, "+", Hit.addLayer, 0);
        p.button(x + w - 96, y + 8, 86, 26, "+ State", Hit.addState, 0);
        let gx = x + 10;
        let gy = y + 44;
        let gw = w - 20;
        let gh = h - 54;
        this.graphX = gx;
        this.graphY = gy;
        this.graphW = gw;
        this.graphH = gh;
        p.box(gx, gy, gw, gh, 8, Rv.stage);
        // A dotted grid, as the editor's stage.
        if (p.drawing) {
            for (let yy = gy + 20; yy < gy + gh; yy += 24) {
                for (let xx = gx + 20; xx < gx + gw; xx += 24) p.box(xx, yy, 1.5, 1.5, 0, 0xFF262626);
            }
        }
        p.clip(gx, gy, gw, gh);
        // Entry and Any State.
        let entryX = gx + 16;
        let entryY = gy + 16;
        let anyX = gx + 16;
        let anyY = gy + gh - 16 - STATE_H;
        let exitX = gx + gw - 126;
        let exitY = gy + gh - 16 - STATE_H;
        this.drawSpecial(entryX, entryY, "Entry", Rv.entry);
        this.drawSpecial(anyX, anyY, "Any State", Rv.any);
        this.drawSpecial(exitX, exitY, "Exit", Rv.exit);
        p.region(anyX, anyY, 110, STATE_H, Hit.anyBox, 0);
        p.region(exitX, exitY, 110, STATE_H, Hit.exitBox, 0);
        if (layer.states.length > 0) {
            let entry = layer.states[min<i32>(layer.entry, layer.states.length - 1)];
            this.link(entryX + 55, entryY + STATE_H * 0.5, 55, gx + entry.x + STATE_W * 0.5, gy + entry.y + STATE_H * 0.5,
                      STATE_W * 0.5, Rv.entry, null, 0, false);
        }
        // Transitions under the states.
        for (let i = 0; i < layer.transitions.length; i++) {
            let t = layer.transitions[i];
            let exit = t.to == EXIT_STATE;
            if (!exit && (t.to < 0 || t.to >= layer.states.length)) continue;
            let toX = exit ? exitX + 55 : gx + layer.states[t.to].x + STATE_W * 0.5;
            let toY = exit ? exitY + STATE_H * 0.5 : gy + layer.states[t.to].y + STATE_H * 0.5;
            let toHalf: f32 = exit ? 55 : STATE_W * 0.5;
            let fx: f32;
            let fy: f32;
            let fromHalf: f32;
            if (t.from == ANY_STATE) {
                fx = anyX + 55;
                fy = anyY + STATE_H * 0.5;
                fromHalf = 55;
            } else {
                if (t.from < 0 || t.from >= layer.states.length) continue;
                let from = layer.states[t.from];
                fx = gx + from.x + STATE_W * 0.5;
                fy = gy + from.y + STATE_H * 0.5;
                fromHalf = STATE_W * 0.5;
            }
            let reverse = false;
            for (let k = 0; k < layer.transitions.length; k++) {
                let o = layer.transitions[k];
                if (o.from == t.to && o.to == t.from) reverse = true;
            }
            let selected = t == this.selTransition && this.selection == Sel.transition;
            this.link(fx, fy, fromHalf, toX, toY, toHalf, selected ? Rv.selection : Rv.link, t, i, reverse);
        }
        // States.
        for (let i = 0; i < layer.states.length; i++) {
            let s = layer.states[i];
            let sx = gx + s.x;
            let sy = gy + s.y;
            let playingState = this.player.currentState(this.layer) == i;
            let pending = this.player.pendingTarget(this.layer) == i;
            let selected = this.selection == Sel.state && this.selState == i;
            p.box(sx, sy, STATE_W, STATE_H, 4, selected ? Rv.selection : Rv.stateFill);
            if (playingState) {
                let run = this.player.playhead(s.animation);
                let anim = this.scene.animations[s.animation];
                if (run >= 0) p.box(sx, sy, STATE_W * <f32>(run / anim.length), STATE_H, 4, Rv.progress);
            }
            p.outline(sx, sy, STATE_W, STATE_H, 4, playingState ? Rv.focus : pending ? Ink.amber : 0x10FFFFFF,
                      playingState || pending ? 2 : 1);
            let a = s.animation >= 0 && s.animation < this.scene.animations.length ? this.scene.animations[s.animation] : null;
            let textInk = selected ? 0xFFF1F1F1 : Rv.stateText;
            if (a != null) p.loopIcon(sx + 10, sy + 16, a.loop, textInk);
            p.label(a != null ? a.name : "?", sx + STATE_W * 0.5 + 6, sy + 9, 12, textInk, 1);
            p.label(i == layer.entry ? "ENTRY" : (a != null && a.loop ? "LOOP" : "ONE SHOT"), sx + STATE_W * 0.5 + 6, sy + 27, 8,
                    selected ? 0xFFCCDDEE : 0xFF666666, 1, true);
            p.region(sx, sy, STATE_W, STATE_H, Hit.state, i);
        }
        p.unclip();
        if (this.connectFrom != -2) {
            p.box(gx + gw * 0.5 - 170, gy + 10, 340, 26, 13, Rv.selection);
            p.label("Click the state (or Exit) the transition goes to", gx + gw * 0.5, gy + 15, 12, 0xFFFFFFFF, 1);
        }
    }

    drawSpecial(x: f32, y: f32, title: string, color: Color): void {
        let p = this.p;
        p.box(x, y, 110, STATE_H, 4, Rv.specialFill);
        p.outline(x, y, 110, STATE_H, 4, color, 1.5);
        p.label(title, x + 55, y + STATE_H * 0.5 - 8, 12, color, 1);
    }

    // An arrow between two boxes, from edge to edge, with a clickable
    // handle at its middle when it is a transition.
    link(x0: f32, y0: f32, half0: f32, x1: f32, y1: f32, half1: f32, color: Color, t: Transition?,
         index: i32, offset: bool): void {
        let p = this.p;
        let dx = x1 - x0;
        let dy = y1 - y0;
        let len = Mathf.max(1, Mathf.sqrt(dx * dx + dy * dy));
        let ux = dx / len;
        let uy = dy / len;
        let shift: f32 = offset ? 7 : 0;
        let ox = -uy * shift;
        let oy = ux * shift;
        let cut0 = edgeDistance(ux, uy, half0, STATE_H * 0.5);
        let cut1 = edgeDistance(ux, uy, half1, STATE_H * 0.5);
        let ax = x0 + ux * cut0 + ox;
        let ay = y0 + uy * cut0 + oy;
        let bx = x1 - ux * (cut1 + 2) + ox;
        let by = y1 - uy * (cut1 + 2) + oy;
        p.arrow(ax, ay, bx, by, color, 2);
        if (t != null) {
            let mx = (ax + bx) * 0.5;
            let my = (ay + by) * 0.5;
            let selected = color == Rv.selection;
            p.circle(mx, my, 9, selected ? Rv.selection : Rv.stateFill);
            p.outline(mx - 9, my - 9, 18, 18, 9, 0x14FFFFFF);
            p.arrow(mx - ux * 3, my - uy * 3, mx + ux * 4, my + uy * 4, selected ? 0xFFFFFFFF : 0xFFB2B2B2, 1);
            p.region(mx - 10, my - 10, 20, 20, Hit.transition, index);
        }
    }

    // --- Inspector ---------------------------------------------------------------------------------

    drawInspector(x: f32, y: f32, w: f32): f32 {
        let top = y;
        let s = this.selection;
        if (s == Sel.node) y = this.inspectNode(this.node, x, y, w);
        else if (s == Sel.animation) y = this.inspectAnimation(x, y, w);
        else if (s == Sel.key) y = this.inspectKey(x, y, w);
        else if (s == Sel.note) y = this.inspectNote(x, y, w);
        else if (s == Sel.state) y = this.inspectState(x, y, w);
        else if (s == Sel.transition) y = this.inspectTransition(x, y, w);
        else if (s == Sel.vm) y = this.inspectVm(x, y, w);
        else if (s == Sel.machine) y = this.inspectMachine(x, y, w);
        else {
            this.p.label("Select a node, keyframe, note, state or transition.", x, y + 4, 12, Ink.faint);
            y += 30;
        }
        return y - top;
    }

    section(title: string, x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        p.box(x, y + 8, w, 1, 0, Ink.line);
        p.label(title, x, y + 16, 10, Ink.faint, 0, true);
        return y + 36;
    }

    nameField(value: string, kind: i32, x: f32, y: f32, w: f32): f32 {
        let editing = this.editKind == kind;
        this.p.field(x, y, w, 30, editing ? this.editBuffer : value, editing, Hit.name, kind);
        return y + 40;
    }

    // A row "label .... control" for steppers and toggles.
    rowLabel(title: string, x: f32, y: f32): void {
        this.p.label(title, x, y + 6, 12, Ink.muted);
    }

    inspectNode(node: SceneNode, x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let tint = node.isMix ? Ink.accent : familyColor(node.instrument!.family);
        p.label(node.isMix ? "MIX NODE" : "INSTRUMENT NODE", x, y + 2, 10, tint, 0, true);
        y += 20;
        y = this.nameField(node.name, Edit.node, x, y, w);
        let instrument = node.instrument;
        if (instrument != null) {
            this.rowLabel("Instrument", x, y);
            p.stepper(x + w - 170, y, 170, 28, instrument.name, Hit.instType, 0);
            y += 36;
            this.rowLabel("Preset", x, y);
            p.stepper(x + w - 170, y, 170, 28, instrument.presetName, Hit.preset, 0);
            y += 36;
            p.label(modelName(instrument.model), x, y, 10, Ink.faint, 0, true);
            y += 10;
            // What to play.
            y = this.section("NOTE", x, y, w);
            let drums = instrument.family == "Drums";
            let spec = node.note;
            if (drums) {
                this.rowLabel("Piece", x, y);
                p.stepper(x + w - 150, y, 150, 28, pieceName(spec.piece), Hit.notePitch, 0);
                y += 36;
            } else {
                this.rowLabel("Note", x, y);
                p.stepper(x + w - 150, y, 72, 28, new Note(spec.midi).name, Hit.notePitch, 0);
                p.stepper(x + w - 72, y, 72, 28, "oct", Hit.noteOctave, 0);
                y += 36;
                this.rowLabel("Chord", x, y);
                let chordName = spec.chord < 0 ? "single note" : pitchClassName(new Note(spec.midi).pitchClass) + qualitySuffix(<ChordQuality>spec.chord);
                p.stepper(x + w - 150, y, 150, 28, chordName, Hit.noteChord, 0);
                y += 36;
            }
            this.rowLabel("Length", x, y);
            p.stepper(x + w - 150, y, 150, 28, lengthName(spec.length), Hit.noteLength, 0);
            y += 36;
            p.slider(x, y, w, "Velocity", formatFixed(spec.velocity, 2), spec.velocity, Hit.noteVelocity, 0, false, tint);
            y += 40;
            let half = (w - GAP) * 0.5;
            p.button(x, y, half, 30, "▶ Audition", Hit.audition, 0);
            p.button(x + half + GAP, y, half, 30, "+ Note at playhead", Hit.addNote, 0, false, tint);
            y += 40;
            // Sound controls.
            y = this.section("SOUND", x, y, w);
            for (let i = 0; i < instrument.controls.length; i++) {
                y = this.propertyRow(node, Prop.control + i, x, y, w, tint);
            }
        }
        y = this.section("MIX", x, y, w);
        for (let k = 0; k < mixPropCount(); k++) {
            y = this.propertyRow(node, k, x, y, w, tint);
        }
        if (node != this.scene.root) {
            y += 6;
            p.button(x, y, w, 30, "Delete node", Hit.deleteNode, 0, false);
            y += 40;
        }
        return y;
    }

    // A keyable, bindable property: ◆ keys it at the playhead, ⛓ binds it.
    propertyRow(node: SceneNode, key: i32, x: f32, y: f32, w: f32, tint: Color): f32 {
        let p = this.p;
        let animation = this.currentAnimation;
        let track = animation != null && this.mode == 0 ? animation.findTrack(node, key) : null;
        let keyed = track != null && track.keys.length > 0;
        let onKey = false;
        if (track != null) {
            for (let i = 0; i < track.keys.length; i++) {
                if (Math.abs(track.keys[i].beat - this.beat) < 1e-6) onKey = true;
            }
        }
        let binding = node.binding(key);
        let value = this.player.value(node, key, this.studio.now() + this.studio.latency);
        // Key and bind buttons.
        // As the editor's key button: hollow grey when not keyed, filled blue
        // on a key, hollow blue when animated between keys.
        if (onKey) p.diamond(x + 6, y + 10, 6, Rv.focus);
        else {
            p.diamond(x + 6, y + 10, 6, keyed ? Rv.focus : Rv.keyOff);
            p.diamond(x + 6, y + 10, 4, Ink.panel);
        }
        p.region(x - 2, y, 18, 22, Hit.propKey, key);
        p.link(x + 18, y + 6, binding != null ? Ink.amber : Rv.keyOff);
        p.region(x + 15, y, 18, 22, Hit.propBind, key);
        let lx = x + 38;
        let lw = w - 38;
        let title = node.propertyName(key);
        if (binding != null) {
            let source = this.scene.viewModel.properties[binding.source];
            p.label(title, lx, y + 3, 12, Ink.muted);
            p.label("← " + source.name, lx + lw, y + 3, 12, Ink.amber, 2);
            return y + 28;
        }
        let options = node.propertyOptions(key);
        if (node.isToggle(key)) {
            p.label(title, lx, y + 3, 12, Ink.muted);
            p.toggle(lx + lw - 34, y + 1, value > 0.5, Hit.propToggle, key, tint);
            return y + 28;
        }
        if (options != null) {
            p.label(title, lx, y + 3, 12, Ink.muted);
            let i = <i32>Math.round(value);
            p.stepper(lx + lw - 140, y - 2, 140, 26, i >= 0 && i < options.length ? options[i] : "?", Hit.propStep, key);
            return y + 30;
        }
        let lo = node.propertyMin(key);
        let hi = node.propertyMax(key);
        let log = key == Prop.lowpass || key == Prop.highpass;
        let t = log ? Math.log(value / lo) / Math.log(hi / lo) : (value - lo) / (hi - lo);
        let text = key < Prop.control ? mixText(key, value) : node.instrument!.controls[key - Prop.control].unit.length > 0
            ? formatFixed(value, Math.abs(hi - lo) >= 100 ? 0 : 2) + " " + node.instrument!.controls[key - Prop.control].unit
            : formatFixed(value, Math.abs(hi - lo) >= 100 ? 0 : 2);
        p.slider(lx, y, lw, title, text, t, Hit.propSlider, key, key == Prop.pan, keyed ? Rv.focus : tint);
        return y + 38;
    }

    inspectAnimation(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let animation = this.currentAnimation;
        if (animation == null) return y;
        p.label("ANIMATION", x, y + 2, 10, Ink.accent, 0, true);
        y += 20;
        y = this.nameField(animation.name, Edit.animation, x, y, w);
        this.rowLabel("Length", x, y);
        p.stepper(x + w - 150, y, 150, 28, formatFixed(animation.bars, 0) + " bars", Hit.animLength, 0);
        y += 36;
        this.rowLabel("Loop", x, y);
        p.toggle(x + w - 34, y + 4, animation.loop, Hit.animLoop, 0);
        y += 34;
        let notes = 0;
        for (let i = 0; i < animation.notes.length; i++) notes += animation.notes[i].events.length;
        p.label(animation.tracks.length.toString() + " keyed properties · " + notes.toString() + " notes", x, y, 11, Ink.faint);
        y += 24;
        p.paragraph("Notes come from the instruments' play functions in code (Animation.write) or from clicks on a Notes row; " +
                    "keys from ◆ next to any property.", x, y, w, 11, Ink.faint);
        y += 46;
        p.button(x, y, w, 30, "Delete animation", Hit.animDelete, 0);
        return y + 40;
    }

    inspectKey(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let key = this.selKey;
        let track = this.selTrack;
        if (key == null || track == null) return y;
        let node = track.node;
        p.label("KEYFRAME", x, y + 2, 10, Ink.amber, 0, true);
        y += 20;
        p.label(node.name + " · " + node.propertyName(track.property), x, y, 14, Ink.text);
        y += 28;
        this.rowLabel("Time", x, y);
        p.stepper(x + w - 150, y, 150, 28, beatName(key.beat, this.scene.meter.beatsPerBar), Hit.keyTime, 0);
        y += 36;
        let lo = node.propertyMin(track.property);
        let hi = node.propertyMax(track.property);
        p.slider(x, y, w, "Value", formatFixed(key.value, Math.abs(hi - lo) >= 100 ? 0 : 2), (key.value - lo) / (hi - lo), Hit.keyValue, 0, false, Ink.amber);
        y += 40;
        this.rowLabel("Interpolation", x, y);
        p.stepper(x + w - 150, y, 150, 28, INTERP_NAMES[<i32>key.interp], Hit.keyInterp, 0);
        y += 40;
        p.button(x, y, w, 30, "Delete keyframe", Hit.keyDelete, 0);
        return y + 40;
    }

    inspectNote(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let event = this.selEvent;
        let notes = this.selNotes;
        if (event == null || notes == null) return y;
        let drums = notes.node.instrument!.family == "Drums";
        p.label("NOTE", x, y + 2, 10, familyColor(notes.node.instrument!.family), 0, true);
        y += 20;
        p.label(notes.node.name, x, y, 14, Ink.text);
        y += 28;
        this.rowLabel(drums ? "Piece" : "Pitch", x, y);
        p.stepper(x + w - 150, y, 150, 28, drums ? pieceName(event.extra) : new Note(event.midi).name, Hit.evPitch, 0);
        y += 36;
        this.rowLabel("Start", x, y);
        p.stepper(x + w - 150, y, 150, 28, beatName(event.beat, this.scene.meter.beatsPerBar), Hit.evStart, 0);
        y += 36;
        this.rowLabel("Length", x, y);
        p.stepper(x + w - 150, y, 150, 28, lengthName(event.length), Hit.evLength, 0);
        y += 36;
        p.slider(x, y, w, "Velocity", formatFixed(event.velocity, 2), event.velocity, Hit.evVelocity, 0);
        y += 44;
        p.button(x, y, w, 30, "Delete note", Hit.evDelete, 0);
        return y + 40;
    }

    inspectState(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let layer = this.scene.machine.layers[this.layer];
        if (this.selState < 0 || this.selState >= layer.states.length) return y;
        let state = layer.states[this.selState];
        p.label("STATE · " + layer.name.toUpperCase(), x, y + 2, 10, Ink.amber, 0, true);
        y += 22;
        this.rowLabel("Animation", x, y);
        let name = state.animation >= 0 && state.animation < this.scene.animations.length ? this.scene.animations[state.animation].name : "?";
        p.stepper(x + w - 150, y, 150, 28, name, Hit.stateAnim, 0);
        y += 36;
        this.rowLabel("Entry state", x, y);
        p.toggle(x + w - 34, y + 4, layer.entry == this.selState, Hit.stateEntry, 0, Ink.mint);
        y += 34;
        // Its transitions.
        y = this.section("TRANSITIONS OUT", x, y, w);
        for (let i = 0; i < layer.transitions.length; i++) {
            let t = layer.transitions[i];
            if (t.from != this.selState) continue;
            let target = this.stateName(layer, t.to);
            p.button(x, y, w, 26, "→ " + target + " · " + quantizeName(t.quantize), Hit.transition, i);
            y += 32;
        }
        p.button(x, y, w, 30, "+ Transition…", Hit.stateConnect, 0, this.connectFrom == this.selState, Ink.accent);
        y += 40;
        p.button(x, y, w, 30, "Delete state", Hit.stateDelete, 0);
        return y + 40;
    }

    inspectTransition(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let t = this.selTransition;
        let layer = this.scene.machine.layers[this.layer];
        if (t == null) return y;
        let from = t.from == ANY_STATE ? "Any State" : this.stateName(layer, t.from);
        let to = this.stateName(layer, t.to);
        p.label("TRANSITION", x, y + 2, 10, Ink.accent, 0, true);
        y += 20;
        p.label(from + "  →  " + to, x, y, 14, Ink.text);
        y += 28;
        this.rowLabel("Lands", x, y);
        p.stepper(x + w - 170, y, 170, 28, quantizeName(t.quantize), Hit.transLand, 0);
        y += 36;
        y = this.section("CONDITIONS", x, y, w);
        let vm = this.scene.viewModel;
        if (t.conditions.length == 0) {
            p.label("None: always taken at its landing point.", x, y, 11, Ink.faint);
            y += 22;
        }
        for (let i = 0; i < t.conditions.length; i++) {
            let c = t.conditions[i];
            let prop = c.property >= 0 && c.property < vm.properties.length ? vm.properties[c.property] : null;
            p.stepper(x, y, w * 0.42, 28, prop != null ? prop.name : "?", Hit.condProp, i);
            if (prop != null && prop.type == VmType.number) {
                p.stepper(x + w * 0.42 + 6, y, w * 0.24, 28, opName(c.op), Hit.condOp, i);
                p.button(x + w - 28, y, 28, 28, "×", Hit.condDelete, i);
                y += 34;
                p.slider(x, y, w - 36, "Value", formatFixed(c.value, 2), c.value, Hit.condValue, i, false, Ink.amber);
                y += 40;
            } else if (prop != null && prop.type == VmType.boolean) {
                p.label("is", x + w * 0.42 + 10, y + 6, 12, Ink.muted);
                p.toggle(x + w * 0.42 + 34, y + 5, c.value > 0.5, Hit.condToggle, i, Ink.amber);
                p.button(x + w - 28, y, 28, 28, "×", Hit.condDelete, i);
                y += 38;
            } else {
                p.label("fired", x + w * 0.42 + 10, y + 6, 12, Ink.muted);
                p.button(x + w - 28, y, 28, 28, "×", Hit.condDelete, i);
                y += 38;
            }
        }
        if (vm.properties.length > 0) {
            p.button(x, y, w, 28, "+ Condition", Hit.addCond, 0);
            y += 38;
        }
        p.button(x, y, w, 30, "Delete transition", Hit.transDelete, 0);
        return y + 40;
    }

    stateName(layer: Layer, index: i32): string {
        if (index == EXIT_STATE) return "Exit";
        if (index < 0 || index >= layer.states.length) return "?";
        let a = layer.states[index].animation;
        return a >= 0 && a < this.scene.animations.length ? this.scene.animations[a].name : "?";
    }

    inspectVm(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let props = this.scene.viewModel.properties;
        if (this.selVm < 0 || this.selVm >= props.length) return y;
        let prop = props[this.selVm];
        let type = prop.type == VmType.number ? "NUMBER" : prop.type == VmType.boolean ? "BOOLEAN" : "TRIGGER";
        p.label("VIEW MODEL · " + type, x, y + 2, 10, Ink.amber, 0, true);
        y += 20;
        y = this.nameField(prop.name, Edit.vm, x, y, w);
        if (prop.type == VmType.number) {
            p.slider(x, y, w, "Value", formatFixed(prop.value, 2), prop.value, Hit.vmValue, this.selVm, false, Ink.amber);
            y += 40;
        } else if (prop.type == VmType.boolean) {
            this.rowLabel("Value", x, y);
            p.toggle(x + w - 34, y + 4, prop.value > 0.5, Hit.vmToggle, this.selVm, Ink.amber);
            y += 34;
        } else {
            p.button(x, y, w, 30, "Fire", Hit.vmFire, this.selVm);
            y += 40;
        }
        p.paragraph("Bind node properties to it with the link button next to them, and test it in transition conditions.", x, y, w, 11, Ink.faint);
        y += 40;
        p.button(x, y, w, 30, "Delete property", Hit.vmDelete, 0);
        return y + 40;
    }

    inspectMachine(x: f32, y: f32, w: f32): f32 {
        let p = this.p;
        let machine = this.scene.machine;
        p.label("STATE MACHINE", x, y + 2, 10, Ink.amber, 0, true);
        y += 22;
        p.paragraph("Each layer plays one animation at a time; layers play together, later layers winning on shared properties.",
                    x, y, w, 11, Ink.faint);
        y += 46;
        y = this.section("LAYER", x, y, w);
        let layer = machine.layers[this.layer];
        y = this.nameField(layer.name, Edit.layer, x, y, w);
        p.label(layer.states.length.toString() + " states · " + layer.transitions.length.toString() + " transitions", x, y, 11, Ink.faint);
        y += 24;
        if (machine.layers.length > 1) {
            p.button(x, y, w, 30, "Delete layer", Hit.layerDelete, 0);
            y += 40;
        }
        return y;
    }

    // --- Input ----------------------------------------------------------------------------------------

    select(kind: i32): void {
        this.commitEdit();
        this.selection = kind;
        this.connectFrom = kind == Sel.state ? this.connectFrom : -2;
    }

    pointerDown(r: Region, at: Vector, pointer: f64): void {
        let kind = r.kind;
        if (kind != Hit.name) this.commitEdit();
        let animation = this.currentAnimation;
        let scene = this.scene;
        if (kind == Hit.node) {
            let node = this.findNode(r.index);
            if (node != null) {
                this.node = node;
                this.select(Sel.node);
            }
        } else if (kind == Hit.nodeToggle) {
            let node = this.findNode(r.index);
            if (node != null) node.expanded = !node.expanded;
        } else if (kind == Hit.addMix) {
            let parent = this.node.isMix ? this.node : this.node.parent!;
            this.node = parent.addMix();
            this.select(Sel.node);
        } else if (kind == Hit.addInstrument) {
            let parent = this.node.isMix ? this.node : this.node.parent!;
            if (scene.studio.instruments.length < 48) {
                this.node = parent.addInstrument(createInstrument(0), "", 0);
                this.select(Sel.node);
            }
        } else if (kind == Hit.deleteNode) {
            let node = this.node;
            if (node != scene.root) {
                let parent = node.parent!;
                node.remove();
                this.node = parent;
                this.select(Sel.node);
            }
        } else if (kind == Hit.anim) {
            this.animation = r.index;
            this.mode = 0;
            this.playhead = Math.min(this.playhead, scene.animations[r.index].length - SNAP);
            this.select(Sel.animation);
        } else if (kind == Hit.addAnim) {
            let a = scene.addAnimation("Animation " + (scene.animations.length + 1).toString(), 2);
            this.animation = scene.animations.indexOf(a);
            this.mode = 0;
            this.select(Sel.animation);
        } else if (kind == Hit.machine) {
            this.mode = 1;
            this.select(Sel.machine);
        } else if (kind == Hit.vm) {
            this.selVm = r.index;
            this.select(Sel.vm);
        } else if (kind == Hit.vmSlider || kind == Hit.vmValue) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.vmToggle) {
            let prop = scene.viewModel.properties[r.index];
            scene.viewModel.set(r.index, prop.value > 0.5 ? 0 : 1);
        } else if (kind == Hit.vmFire) {
            scene.viewModel.fire(r.index);
        } else if (kind == Hit.addVm) {
            let names = ["number", "toggle", "trigger"];
            let base = names[r.index];
            let n = 1;
            while (scene.viewModel.find(base + n.toString()) >= 0) n++;
            this.selVm = scene.viewModel.add(base + n.toString(), <VmType>r.index, 0);
            this.select(Sel.vm);
        } else if (kind == Hit.play) {
            if (this.mode == 1) this.player.play();
            else this.player.playAnimation(this.animation);
        } else if (kind == Hit.stop) {
            this.player.stop();
        } else if (kind == Hit.tempo) {
            let back = at.x < r.x + r.w * 0.4;
            scene.tempo.bpm = Math.max(40, Math.min(220, scene.tempo.bpm + (back ? -2 : 2)));
        } else if (kind == Hit.mode) {
            this.mode = r.index;
            this.select(this.mode == 1 ? Sel.machine : Sel.animation);
        } else if (kind == Hit.ruler) {
            this.drag = Hit.ruler;
            this.playhead = this.beatAt(at.x);
        } else if (kind == Hit.propRow) {
            let row = this.rows[r.index];
            let track = row.track!;
            let b = this.beatAt(at.x);
            let k = track.setKey(b, track.valueAt(b));
            this.selKey = k;
            this.selTrack = track;
            this.node = row.node;
            this.select(Sel.key);
            this.playhead = b;
        } else if (kind == Hit.key) {
            let row = this.rows[r.index];
            this.selTrack = row.track;
            this.selKey = row.track!.keys[r.index2];
            this.node = row.node;
            this.select(Sel.key);
            this.drag = Hit.key;
            this.playhead = this.selKey!.beat;
        } else if (kind == Hit.notesRow) {
            let row = this.rows[r.index];
            if (animation != null) {
                let b = this.beatAt(at.x);
                let events = this.notesFromSpec(row.node, b);
                let track = animation.notesFor(row.node);
                for (let i = 0; i < events.length; i++) track.add(events[i]);
                this.selEvent = events[0];
                this.selNotes = track;
                this.node = row.node;
                this.select(Sel.note);
                this.audition(row.node);
            }
        } else if (kind == Hit.note) {
            let row = this.rows[r.index];
            let notes = row.notes!;
            this.selEvent = notes.events[r.index2];
            this.selNotes = notes;
            this.node = row.node;
            this.select(Sel.note);
            this.drag = Hit.note;
            this.dragOffsetX = <f32>this.beatAt(at.x, false) - <f32>this.selEvent!.beat;
        } else if (kind == Hit.layerTab) {
            this.layer = r.index;
            this.select(Sel.machine);
        } else if (kind == Hit.addLayer) {
            scene.machine.addLayer();
            this.layer = scene.machine.layers.length - 1;
            this.select(Sel.machine);
        } else if (kind == Hit.addState) {
            let layer = scene.machine.layers[this.layer];
            let a = max<i32>(0, this.animation);
            this.selState = layer.addState(min<i32>(a, scene.animations.length - 1));
            this.select(Sel.state);
        } else if (kind == Hit.state) {
            let layer = scene.machine.layers[this.layer];
            if (this.connectFrom != -2) {
                if (this.connectFrom != r.index) {
                    this.selTransition = layer.connect(this.connectFrom, r.index);
                    this.connectFrom = -2;
                    this.select(Sel.transition);
                    return;
                }
                this.connectFrom = -2;
            }
            this.selState = r.index;
            this.select(Sel.state);
            let s = layer.states[r.index];
            this.drag = Hit.state;
            this.dragOffsetX = at.x - (this.graphX + s.x);
            this.dragOffsetY = at.y - (this.graphY + s.y);
        } else if (kind == Hit.exitBox) {
            if (this.connectFrom != -2 && this.connectFrom != ANY_STATE) {
                this.selTransition = scene.machine.layers[this.layer].connect(this.connectFrom, EXIT_STATE);
                this.connectFrom = -2;
                this.select(Sel.transition);
            }
        } else if (kind == Hit.anyBox) {
            this.connectFrom = ANY_STATE;
            this.selection = Sel.state;
            this.selState = -1;
        } else if (kind == Hit.transition) {
            this.selTransition = scene.machine.layers[this.layer].transitions[r.index];
            this.select(Sel.transition);
        } else {
            this.inspectorDown(r, at);
        }
    }

    inspectorDown(r: Region, at: Vector): void {
        let kind = r.kind;
        let scene = this.scene;
        let back = at.x < r.x + r.w * 0.4;
        let delta = back ? -1 : 1;
        let node = this.node;
        let animation = this.currentAnimation;
        if (kind == Hit.name) {
            this.beginEdit(r.index);
        } else if (kind == Hit.propSlider) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.propToggle) {
            this.setProperty(node, r.index, this.player.value(node, r.index, this.studio.now()) > 0.5 ? 0 : 1);
        } else if (kind == Hit.propStep) {
            let options = node.propertyOptions(r.index)!;
            let v = <f64>wrap(<i32>Math.round(this.player.value(node, r.index, this.studio.now())) + delta, options.length);
            this.setProperty(node, r.index, v);
        } else if (kind == Hit.propKey) {
            this.toggleKey(node, r.index);
        } else if (kind == Hit.propBind) {
            this.cycleBinding(node, r.index);
        } else if (kind == Hit.instType) {
            let type = wrap(node.instrumentType + delta, instrumentTypeCount());
            node.replaceInstrument(createInstrument(type), type);
            this.selKey = null;
        } else if (kind == Hit.preset) {
            let instrument = node.instrument!;
            let count = instrument.presets.length;
            if (count > 0) {
                let current = instrument.activePreset < 0 ? 0 : instrument.activePreset;
                instrument.applyPreset(wrap(current + delta, count));
                node.captureControls();
            }
        } else if (kind == Hit.notePitch) {
            if (node.instrument!.family == "Drums") node.note.piece = wrap(node.note.piece + delta, Piece.count);
            else node.note.midi = Math.max(0, Math.min(127, node.note.midi + <f64>delta));
            this.audition(node);
        } else if (kind == Hit.noteOctave) {
            node.note.midi = Math.max(0, Math.min(127, node.note.midi + <f64>(delta * 12)));
            this.audition(node);
        } else if (kind == Hit.noteChord) {
            let index = node.note.chord < 0 ? -1 : QUALITIES.indexOf(<ChordQuality>node.note.chord);
            index = wrap(index + 1 + delta, QUALITIES.length + 1) - 1;
            node.note.chord = index < 0 ? -1 : <i32>QUALITIES[index];
            this.audition(node);
        } else if (kind == Hit.noteLength) {
            node.note.length = stepLength(node.note.length, delta);
        } else if (kind == Hit.noteVelocity) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.audition) {
            this.audition(node);
        } else if (kind == Hit.addNote) {
            if (animation != null && !node.isMix) {
                let events = this.notesFromSpec(node, Math.min(this.beat, animation.length - SNAP));
                let track = animation.notesFor(node);
                for (let i = 0; i < events.length; i++) track.add(events[i]);
                this.audition(node);
            }
        } else if (kind == Hit.animLength) {
            if (animation != null) animation.bars = Math.max(1, Math.min(16, animation.bars + <f64>delta));
        } else if (kind == Hit.animLoop) {
            if (animation != null) animation.loop = !animation.loop;
        } else if (kind == Hit.animDelete) {
            if (animation != null && scene.animations.length > 0) {
                scene.removeAnimation(this.animation);
                this.animation = max<i32>(0, min<i32>(this.animation, scene.animations.length - 1));
                this.selection = Sel.none;
            }
        } else if (kind == Hit.keyTime) {
            let key = this.selKey;
            let track = this.selTrack;
            if (key != null && track != null && animation != null) {
                key.beat = Math.max(0, Math.min(animation.length, key.beat + SNAP * <f64>delta));
                track.sort();
                this.playhead = key.beat;
            }
        } else if (kind == Hit.keyValue) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.keyInterp) {
            let key = this.selKey;
            if (key != null) key.interp = <Interp>wrap(<i32>key.interp + delta, 3);
        } else if (kind == Hit.keyDelete) {
            let key = this.selKey;
            let track = this.selTrack;
            if (key != null && track != null && animation != null) {
                track.removeKey(key);
                if (track.keys.length == 0) animation.removeTrack(track);
                this.selKey = null;
                this.selection = Sel.node;
            }
        } else if (kind == Hit.evPitch) {
            let event = this.selEvent;
            if (event != null) {
                if (this.selNotes!.node.instrument!.family == "Drums") event.extra = wrap(event.extra + delta, Piece.count);
                else event.midi = Math.max(0, Math.min(127, event.midi + <f64>delta));
                this.auditionEvent(this.selNotes!.node, event);
            }
        } else if (kind == Hit.evStart) {
            let event = this.selEvent;
            if (event != null && animation != null) {
                event.beat = Math.max(0, Math.min(animation.length - SNAP, event.beat + SNAP * <f64>delta));
                this.selNotes!.sort();
            }
        } else if (kind == Hit.evLength) {
            let event = this.selEvent;
            if (event != null) event.length = stepLength(event.length, delta);
        } else if (kind == Hit.evVelocity) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.evDelete) {
            let event = this.selEvent;
            if (event != null) {
                this.selNotes!.remove(event);
                this.selEvent = null;
                this.selection = Sel.node;
            }
        } else if (kind == Hit.stateAnim) {
            let layer = scene.machine.layers[this.layer];
            if (this.selState >= 0 && scene.animations.length > 0) {
                let state = layer.states[this.selState];
                state.animation = wrap(state.animation + delta, scene.animations.length);
            }
        } else if (kind == Hit.stateEntry) {
            scene.machine.layers[this.layer].entry = this.selState;
        } else if (kind == Hit.stateConnect) {
            this.connectFrom = this.connectFrom == this.selState ? -2 : this.selState;
        } else if (kind == Hit.stateDelete) {
            scene.machine.layers[this.layer].removeState(this.selState);
            this.selState = -1;
            this.selection = Sel.machine;
        } else if (kind == Hit.transLand) {
            let t = this.selTransition;
            if (t != null) t.quantize = <Quantize>wrap(<i32>t.quantize + delta, 4);
        } else if (kind == Hit.condProp) {
            let t = this.selTransition;
            if (t != null) {
                let c = t.conditions[r.index];
                c.property = wrap(c.property + delta, scene.viewModel.properties.length);
                let type = scene.viewModel.properties[c.property].type;
                if (type != VmType.number) {
                    c.op = Op.equal;
                    c.value = 1;
                }
            }
        } else if (kind == Hit.condOp) {
            let t = this.selTransition;
            if (t != null) {
                let c = t.conditions[r.index];
                c.op = <Op>wrap(<i32>c.op + delta, 6);
            }
        } else if (kind == Hit.condValue) {
            this.beginSlider(kind, r, at);
        } else if (kind == Hit.condToggle) {
            let t = this.selTransition;
            if (t != null) {
                let c = t.conditions[r.index];
                c.value = c.value > 0.5 ? 0 : 1;
            }
        } else if (kind == Hit.condDelete) {
            let t = this.selTransition;
            if (t != null) t.conditions.splice(r.index, 1);
        } else if (kind == Hit.addCond) {
            let t = this.selTransition;
            if (t != null && scene.viewModel.properties.length > 0) {
                let prop = scene.viewModel.properties[0];
                t.conditions.push(new Condition(0, prop.type == VmType.number ? Op.greater : Op.equal,
                                                prop.type == VmType.number ? 0.5 : 1));
            }
        } else if (kind == Hit.transDelete) {
            let t = this.selTransition;
            if (t != null) {
                scene.machine.layers[this.layer].removeTransition(t);
                this.selTransition = null;
                this.selection = Sel.machine;
            }
        } else if (kind == Hit.vmDelete) {
            this.deleteVm(this.selVm);
        } else if (kind == Hit.layerDelete) {
            if (scene.machine.layers.length > 1) {
                this.player.stop();
                scene.machine.layers.splice(this.layer, 1);
                this.layer = 0;
            }
        }
    }

    // --- Editing helpers ---------------------------------------------------------------------------------

    // Writes a property: the key at the playhead when the animation keys it,
    // its base value otherwise (as Rive's auto-key).
    setProperty(node: SceneNode, key: i32, value: f64): void {
        let animation = this.currentAnimation;
        if (animation != null && this.mode == 0) {
            let track = animation.findTrack(node, key);
            if (track != null && track.keys.length > 0) {
                track.setKey(Math.round(this.beat / SNAP) * SNAP, value);
                return;
            }
        }
        node.setBase(key, value);
    }

    toggleKey(node: SceneNode, key: i32): void {
        let animation = this.currentAnimation;
        if (animation == null) return;
        this.mode = 0;
        let beat = Math.min(animation.length, Math.round(this.beat / SNAP) * SNAP);
        let track = animation.track(node, key);
        for (let i = 0; i < track.keys.length; i++) {
            if (Math.abs(track.keys[i].beat - beat) < 1e-6) {
                track.removeKey(track.keys[i]);
                if (track.keys.length == 0) animation.removeTrack(track);
                return;
            }
        }
        let value = this.player.value(node, key, this.studio.now());
        track.setKey(beat, value);
    }

    cycleBinding(node: SceneNode, key: i32): void {
        let props = this.scene.viewModel.properties;
        let current = node.binding(key);
        let start = current != null ? current.source + 1 : 0;
        let wanted = node.isToggle(key) ? VmType.boolean : VmType.number;
        for (let i = start; i < props.length; i++) {
            if (props[i].type == wanted) {
                node.bind(key, i);
                return;
            }
        }
        node.bind(key, -1);
    }

    deleteVm(index: i32): void {
        let vm = this.scene.viewModel;
        if (index < 0 || index >= vm.properties.length) return;
        vm.properties.splice(index, 1);
        let nodes = this.scene.nodes();
        for (let n = 0; n < nodes.length; n++) {
            let node = nodes[n];
            let kept = new Array<Binding>();
            for (let i = 0; i < node.bindings.length; i++) {
                let b = node.bindings[i];
                if (b.source == index) continue;
                if (b.source > index) b.source--;
                kept.push(b);
            }
            node.bindings = kept;
        }
        let layers = this.scene.machine.layers;
        for (let l = 0; l < layers.length; l++) {
            for (let t = 0; t < layers[l].transitions.length; t++) {
                let transition = layers[l].transitions[t];
                let conditions = new Array<Condition>();
                for (let c = 0; c < transition.conditions.length; c++) {
                    let condition = transition.conditions[c];
                    if (condition.property == index) continue;
                    if (condition.property > index) condition.property--;
                    conditions.push(condition);
                }
                transition.conditions = conditions;
            }
        }
        this.selVm = -1;
        this.selection = Sel.none;
    }

    notesFromSpec(node: SceneNode, beat: f64): Array<Event> {
        let out = new Array<Event>();
        let spec = node.note;
        let drums = node.instrument!.family == "Drums";
        let pitches = new Array<f64>();
        if (drums || spec.chord < 0) {
            pitches.push(drums ? 60 : spec.midi);
        } else {
            let notes = Chord.of(new Note(spec.midi), <ChordQuality>spec.chord).notes();
            for (let i = 0; i < notes.length; i++) pitches.push(notes[i].midi);
        }
        for (let i = 0; i < pitches.length; i++) {
            let e = new Event();
            e.beat = beat;
            e.length = spec.length;
            e.midi = pitches[i];
            e.velocity = spec.velocity;
            if (drums) e.extra = spec.piece;
            out.push(e);
        }
        return out;
    }

    audition(node: SceneNode): void {
        let instrument = node.instrument;
        if (instrument == null) return;
        let events = this.notesFromSpec(node, 0);
        instrument.score.sync();
        for (let i = 0; i < events.length; i++) {
            let e = events[i];
            instrument.note(e.midi, Math.min(e.length, 2), e.velocity, null, e.extra);
        }
    }

    auditionEvent(node: SceneNode, event: Event): void {
        let instrument = node.instrument;
        if (instrument == null) return;
        instrument.score.sync();
        instrument.note(event.midi, Math.min(event.length, 1), event.velocity, null, event.extra);
    }

    beginSlider(kind: i32, r: Region, at: Vector): void {
        this.drag = kind;
        this.dragIndex = r.index;
        this.dragX = r.x + 6;
        this.dragW = r.w - 12;
        this.applySlider(at);
    }

    applySlider(at: Vector): void {
        let t = <f64>Mathf.min(1, Mathf.max(0, (at.x - this.dragX) / this.dragW));
        let kind = this.drag;
        if (kind == Hit.vmSlider || kind == Hit.vmValue) {
            this.scene.viewModel.set(this.dragIndex, t);
        } else if (kind == Hit.propSlider) {
            let node = this.node;
            let key = this.dragIndex;
            let lo = node.propertyMin(key);
            let hi = node.propertyMax(key);
            let log = key == Prop.lowpass || key == Prop.highpass;
            this.setProperty(node, key, log ? lo * Math.pow(hi / lo, t) : lo + (hi - lo) * t);
        } else if (kind == Hit.noteVelocity) {
            this.node.note.velocity = t;
        } else if (kind == Hit.keyValue) {
            let key = this.selKey;
            let track = this.selTrack;
            if (key != null && track != null) {
                let lo = track.node.propertyMin(track.property);
                let hi = track.node.propertyMax(track.property);
                key.value = lo + (hi - lo) * t;
            }
        } else if (kind == Hit.evVelocity) {
            let event = this.selEvent;
            if (event != null) event.velocity = t;
        } else if (kind == Hit.condValue) {
            let tr = this.selTransition;
            if (tr != null) tr.conditions[this.dragIndex].value = Math.round(t * 100) / 100;
        }
    }

    pointerMove(at: Vector, pointer: f64, under: Region?): bool {
        let kind = this.drag;
        if (kind == 0) return false;
        if (kind == Hit.ruler) {
            this.playhead = this.beatAt(at.x);
        } else if (kind == Hit.key) {
            let key = this.selKey;
            let track = this.selTrack;
            if (key != null && track != null) {
                key.beat = this.beatAt(at.x);
                track.sort();
                this.playhead = key.beat;
            }
        } else if (kind == Hit.note) {
            let event = this.selEvent;
            if (event != null) {
                let b = <f64>this.beatAt(at.x, false) - <f64>this.dragOffsetX;
                event.beat = Math.max(0, Math.round(b / SNAP) * SNAP);
                this.selNotes!.sort();
            }
        } else if (kind == Hit.state) {
            let layer = this.scene.machine.layers[this.layer];
            if (this.selState >= 0 && this.selState < layer.states.length) {
                let s = layer.states[this.selState];
                s.x = Mathf.max(130, Mathf.min(this.graphW - STATE_W - 4, at.x - this.graphX - this.dragOffsetX));
                s.y = Mathf.max(4, Mathf.min(this.graphH - STATE_H - 4, at.y - this.graphY - this.dragOffsetY));
            }
        } else {
            this.applySlider(at);
        }
        return true;
    }

    pointerUp(pointer: f64): void {
        this.drag = 0;
    }

    cancel(pointer: f64): void {
        this.drag = 0;
    }

    // --- Text and keys -------------------------------------------------------------------------------------

    beginEdit(kind: i32): void {
        this.commitEdit();
        this.editKind = kind;
        this.editBuffer = this.currentName(kind);
    }

    currentName(kind: i32): string {
        if (kind == Edit.node) return this.node.name;
        if (kind == Edit.animation) {
            let a = this.currentAnimation;
            return a != null ? a.name : "";
        }
        if (kind == Edit.vm) return this.selVm >= 0 ? this.scene.viewModel.properties[this.selVm].name : "";
        if (kind == Edit.layer) return this.scene.machine.layers[this.layer].name;
        return "";
    }

    commitEdit(): void {
        let kind = this.editKind;
        if (kind == Edit.none) return;
        this.editKind = Edit.none;
        let name = this.editBuffer.trim();
        if (name.length == 0) return;
        if (kind == Edit.node) this.node.name = name;
        else if (kind == Edit.animation) {
            let a = this.currentAnimation;
            if (a != null) a.name = name;
        } else if (kind == Edit.vm && this.selVm >= 0) this.scene.viewModel.properties[this.selVm].name = name;
        else if (kind == Edit.layer) this.scene.machine.layers[this.layer].name = name;
    }

    textEvent(event: TextInput): bool {
        if (this.editKind == Edit.none) return false;
        this.editBuffer += event.text;
        return true;
    }

    keyboardEvent(event: KeyboardEvent): bool {
        if (event.phase != "down" && event.phase != "repeat") return this.editKind != Edit.none;
        let code = <i32>event.key;
        if (this.editKind != Edit.none) {
            if (code == 259 && this.editBuffer.length > 0) {
                this.editBuffer = this.editBuffer.substring(0, this.editBuffer.length - 1);
            } else if (code == 257 || code == 258) {
                this.commitEdit();
            } else if (code == 256) {
                this.editKind = Edit.none;
            }
            return true;
        }
        if (event.phase != "down") return false;
        if (code == 32) {
            if (this.player.playing) this.player.stop();
            else if (this.mode == 1) this.player.play();
            else this.player.playAnimation(this.animation);
            return true;
        }
        if (code == 259 || code == 261) {
            if (this.selection == Sel.key) {
                let r = new Region();
                r.kind = Hit.keyDelete;
                this.inspectorDown(r, Vector.xy(0, 0));
                return true;
            }
            if (this.selection == Sel.note) {
                let r = new Region();
                r.kind = Hit.evDelete;
                this.inspectorDown(r, Vector.xy(0, 0));
                return true;
            }
        }
        return false;
    }
}


// Where a note sits vertically in its row: drum pieces, or pitch.
function noteY(event: Event): f64 {
    return event.extra != 0 && event.midi == 60 ? <f64>event.extra : event.midi;
}

function edgeDistance(ux: f32, uy: f32, hw: f32, hh: f32): f32 {
    let ax = Mathf.abs(ux);
    let ay = Mathf.abs(uy);
    let tx = ax > 1e-4 ? hw / ax : <f32>1e9;
    let ty = ay > 1e-4 ? hh / ay : <f32>1e9;
    return Mathf.min(tx, ty);
}

function lengthName(beats: f64): string {
    for (let i = 0; i < LENGTHS.length; i++) {
        if (Math.abs(LENGTHS[i] - beats) < 1e-6) return LENGTH_NAMES[i];
    }
    return formatFixed(beats, 2) + " beats";
}

function stepLength(beats: f64, delta: i32): f64 {
    let index = 2;
    for (let i = 0; i < LENGTHS.length; i++) {
        if (Math.abs(LENGTHS[i] - beats) < 1e-6) index = i;
    }
    return LENGTHS[max<i32>(0, min<i32>(LENGTHS.length - 1, index + delta))];
}

function beatName(beat: f64, perBar: f64): string {
    let barNumber = <i32>Math.floor(beat / perBar) + 1;
    let within = beat - <f64>(barNumber - 1) * perBar + 1;
    return "bar " + barNumber.toString() + " · " + formatFixed(within, within % 1 == 0 ? 0 : 2);
}
