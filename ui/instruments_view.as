// The Instruments tab: pick an instrument, set the musical context (root,
// octave, chord, scale, degree, length, velocity, arpeggio), run its
// demonstrations, choose a preset and tweak its sound and mix live, and play
// it from the keyboard (or pads for drums).
//
// Responsive: wide areas get a list sidebar and side-by-side Sound and Mix
// panels; narrow ones a drawer and stacked panels. Grids pick their column
// count from the width and the keyboard grows by whole octaves.

import { Color } from "rive/color";
import { Vector } from "rive/vector";
import { KeyboardEvent } from "rive/events";
import { formatFixed } from "rive/format";
import { Painter, Region, Grid, Ink, GAP, FAMILIES, FAMILY_COLORS, familyColor } from "./painter";
import { Studio } from "../studio/studio";
import { Band } from "../instruments/catalog";
import { Instrument, PlayContext } from "../instruments/instrument";
import { DrumKit, pieceName } from "../instruments/drums";
import { Mix, Piece } from "../engine/protocol";
import { ChordQuality, qualitySuffix } from "../music/chord";
import { ScaleType, scaleTypeCount, scaleTypeName } from "../music/scale";
import { PitchClass, pitchClassName } from "../music/pitch";
import { Arp, arpCount, arpName } from "../music/phrase";
import { Velocity } from "../music/time";

// The qualities offered by the chord picker.
export const QUALITIES: StaticArray<ChordQuality> = [
    ChordQuality.major, ChordQuality.minor, ChordQuality.dominant7, ChordQuality.major7,
    ChordQuality.minor7, ChordQuality.sus2, ChordQuality.sus4, ChordQuality.diminished,
    ChordQuality.augmented, ChordQuality.add9, ChordQuality.dominant9, ChordQuality.minor9,
    ChordQuality.halfDiminished7, ChordQuality.diminished7, ChordQuality.major6,
];
const LENGTHS: StaticArray<f64> = [0.25, 0.5, 1, 2, 4];
const LENGTH_NAMES: StaticArray<string> = ["1/16", "1/8", "1/4", "1/2", "whole"];
const VELOCITIES: StaticArray<f64> = [Velocity.pp, Velocity.p, Velocity.mp, Velocity.mf, Velocity.f, Velocity.ff];
const VELOCITY_NAMES: StaticArray<string> = ["pp", "p", "mp", "mf", "f", "ff"];
const PICKER_NAMES: StaticArray<string> = ["Root", "Octave", "Chord", "Scale", "Degree", "Length", "Velocity", "Arpeggio"];

// Computer keys played as piano keys, from C of the context octave:
// A W S E D F T G Y H U J K O L P ;
const PIANO_KEYS: StaticArray<i32> = [65, 87, 83, 69, 68, 70, 84, 71, 89, 72, 85, 74, 75, 79, 76, 80, 59];

export const MIX_NAMES: StaticArray<string> = ["Volume", "Pan", "Reverb", "Delay", "Drive", "Chorus", "Low-pass", "Width"];
export const MIX_FIELDS: StaticArray<i32> = [Mix.volume, Mix.pan, Mix.reverb, Mix.delay, Mix.drive, Mix.chorus, Mix.lowpass, Mix.width];
const MIX_MIN: StaticArray<f64> = [0, -1, 0, 0, 0, 0, 150, 0];
const MIX_MAX: StaticArray<f64> = [1.5, 1, 1, 1, 1, 1, 20000, 2];

const TILE_W: f32 = 158;
const TILE_H: f32 = 60;

// Region kinds of this view.
namespace Hit {
    export const instrument: i32 = 1;
    export const picker: i32 = 2;
    export const action: i32 = 3;
    export const control: i32 = 4;
    export const mix: i32 = 5;
    export const mute: i32 = 6;
    export const solo: i32 = 7;
    export const key: i32 = 8;
    export const pad: i32 = 9;
    export const tempo: i32 = 10;
    export const menu: i32 = 11;
    export const scrim: i32 = 12;
    export const preset: i32 = 13;
    // Not a region: what a drag is doing.
    export const presetScroll: i32 = 14;
}

// Scroll area ids.
namespace Area {
    export const main: i32 = 1;
    export const sidebar: i32 = 2;
    export const drawer: i32 = 3;
    export const presets: i32 = 4;
}

class HeldKey {
    midi: i32 = 0;
    id: i32 = -1;
    pointer: f64 = 0;
}

export class InstrumentsView {
    p: Painter;
    studio: Studio;
    band: Band;
    context: PlayContext = new PlayContext();
    selected: i32 = 0;
    qualityIndex: i32 = 0;
    lengthIndex: i32 = 2;
    velocityIndex: i32 = 3;
    levels: Array<f64> = new Array<f64>();
    flash: Array<f64> = new Array<f64>();
    lastAction: i32 = -1;
    narrow: bool = false;
    drawerOpen: bool = false;
    viewH: f32 = 800;
    sidebarW: f32 = 0;
    // Drag state.
    dragKind: i32 = 0;
    dragIndex: i32 = 0;
    dragX: f32 = 0;
    dragW: f32 = 1;
    dragLastX: f32 = 0;
    pendingPreset: i32 = -1;
    pressX: f32 = 0;
    held: Array<HeldKey> = new Array<HeldKey>();

    constructor(painter: Painter, studio: Studio, band: Band) {
        this.p = painter;
        this.studio = studio;
        this.band = band;
        for (let i = 0; i < band.all.length; i++) {
            this.levels.push(0);
            this.flash.push(0);
        }
    }

    get instrument(): Instrument {
        return this.band.all[this.selected];
    }

    advance(seconds: f64): void {
        for (let i = 0; i < this.band.all.length; i++) {
            let level = this.studio.level(this.band.all[i]);
            this.levels[i] = Math.max(level, this.levels[i] * Math.pow(0.02, seconds));
            this.flash[i] = Math.max(0, this.flash[i] - seconds * 3);
        }
    }

    // Lays the view out in the rectangle.
    layout(x: f32, y: f32, w: f32, h: f32, narrow: bool): void {
        let p = this.p;
        this.narrow = narrow;
        if (!narrow) this.drawerOpen = false;
        this.viewH = h;
        let pad: f32 = narrow ? 14 : 22;
        this.sidebarW = narrow ? 0 : Mathf.min(250, Mathf.max(200, w * 0.19));
        let x0 = x + (narrow ? pad : this.sidebarW + pad);
        let x1 = x + w - pad;
        let scroll = p.scrollArea(Area.main, x0 - pad, y, x1 - x0 + pad * 2, h);
        let bottom = this.drawMain(x0, x1, y + pad - scroll, y, pad);
        p.extent(Area.main, bottom + scroll + pad - y, h);
        if (!narrow) this.drawSidebar(x, y, this.sidebarW, h);
        if (narrow && this.drawerOpen) this.drawDrawer(x, y, w, h);
    }

    // The instrument list, shared by the sidebar and the drawer.
    drawList(x: f32, w: f32, top: f32): f32 {
        let p = this.p;
        let band = this.band;
        let y = top;
        for (let f = 0; f < FAMILIES.length; f++) {
            let family = FAMILIES[f];
            let first = true;
            for (let i = 0; i < band.all.length; i++) {
                let instrument = band.all[i];
                if (instrument.family != family) continue;
                if (first) {
                    first = false;
                    p.label(family.toUpperCase(), x + 12, y + 3, 10, Ink.faint, 0, true);
                    y += 18;
                }
                let selected = i == this.selected;
                if (selected) p.box(x, y, w, 22, 6, Ink.panel2);
                p.circle(x + 16, y + 11, 4, FAMILY_COLORS[f]);
                p.label(instrument.name, x + 28, y + 3, 13, selected ? Ink.text : Ink.muted);
                let level = <f32>Math.min(1, this.levels[i] * 2.5);
                p.box(x + w - 52, y + 9, 40, 4, 2, Ink.line);
                p.box(x + w - 52, y + 9, 40 * level, 4, 2, level > 0.9 ? Ink.hot : Ink.mint);
                p.region(x, y, w, 22, Hit.instrument, i);
                y += 23;
            }
            y += 3;
        }
        return y;
    }

    drawSidebar(x: f32, y: f32, width: f32, h: f32): void {
        let p = this.p;
        p.box(x, y, width, h, 0, Ink.panel);
        let listTop = y + 64;
        let footer: f32 = 30;
        let scroll = p.scrollArea(Area.sidebar, x, listTop, width, h - (listTop - y) - footer);
        p.clip(x, listTop, width, h - (listTop - y) - footer);
        let bottom = this.drawList(x + 10, width - 20, listTop + 4 - scroll);
        p.unclip();
        p.extent(Area.sidebar, bottom + scroll - listTop, h - (listTop - y) - footer);
        p.dropOutside(x, listTop, width, h - (listTop - y) - footer, Hit.instrument);
        p.label("INSTRUMENTS", x + 22, y + 18, 10, Ink.faint, 0, true);
        p.label("Lab", x + 22, y + 32, 20, Ink.text);
        p.label(this.engineInfo(), x + 22, y + h - 22, 10, Ink.faint, 0, true);
    }

    drawDrawer(x: f32, y: f32, W: f32, H: f32): void {
        let p = this.p;
        p.box(x, y, W, H, 0, Ink.scrim);
        p.region(x, y, W, H, Hit.scrim, 0);
        let width = Mathf.min(300, W * 0.86);
        p.box(x, y, width, H, 0, Ink.panel);
        let listTop = y + 64;
        let scroll = p.scrollArea(Area.drawer, x, listTop, width, H - 64);
        p.clip(x, listTop, width, H - 64);
        let bottom = this.drawList(x + 10, width - 20, listTop + 4 - scroll);
        p.unclip();
        p.extent(Area.drawer, bottom + scroll + 12 - listTop, H - 64);
        p.dropOutside(x, listTop, width, H - 64, Hit.instrument);
        p.label("Instruments", x + 18, y + 22, 20, Ink.text);
        p.label("×", x + width - 22, y + 18, 24, Ink.muted, 2);
        p.region(x + width - 50, y + 10, 44, 44, Hit.scrim, 0);
    }

    engineInfo(): string {
        let status = this.studio.status;
        if (!this.studio.running) return "audio off";
        return formatFixed(status.sampleRate / 1000, 1) + " kHz  " + status.voices.toString() + " voices";
    }

    // The main column from `top`; returns its bottom.
    drawMain(x0: f32, x1: f32, top: f32, areaTop: f32, pad: f32): f32 {
        let p = this.p;
        let width = x1 - x0;
        let instrument = this.instrument;
        let tint = familyColor(instrument.family);
        let y = top;

        // Title row: (menu), name, tag and the live tempo.
        let titleSize: f32 = this.narrow ? 22 : 28;
        let nameX = x0;
        if (this.narrow) {
            p.button(x0, y, 40, 34, "", Hit.menu, 0);
            for (let i = 0; i < 3; i++) p.box(x0 + 12, y + 11 + <f32>i * 5, 16, 2, 1, Ink.text);
            nameX = x0 + 52;
        }
        p.label(instrument.name, nameX, y + (this.narrow ? 4 : 0), titleSize, Ink.text);
        this.drawTempo(x1 - 120, y);
        y += titleSize + 12;
        p.label(instrument.family.toUpperCase() + " · " + modelName(instrument.model), x0, y, 11, tint, 0, true);
        y += 20;
        y += p.paragraph(instrument.summary, x0, y, width, 13, Ink.muted) + 16;

        // Musical context pickers.
        let pickers = new Grid(x0, y, width, PICKER_NAMES.length, 104, 8, 46, 54, true);
        for (let i = 0; i < PICKER_NAMES.length; i++) {
            this.drawPicker(i, pickers.cellX(i), pickers.cellY(i), pickers.cellW);
        }
        y += pickers.height + 18;

        // Actions.
        p.label("PLAY", x0, y, 10, Ink.faint, 0, true);
        y += 18;
        let actions = instrument.actions;
        let grid = new Grid(x0, y, width, actions.length, 120, 7, 34, 42);
        for (let a = 0; a < actions.length; a++) {
            let flashing = this.flash[this.selected] > 0 && a == this.lastAction;
            p.button(grid.cellX(a), grid.cellY(a), grid.cellW, 34, actions[a], Hit.action, a, flashing, tint);
        }
        y += grid.height + 20;

        // Sound and mix: side by side when there is room, stacked otherwise.
        let sideBySide = width >= 820;
        let soundW = sideBySide ? Mathf.floor((width - 16) * 0.6) : width;
        let mixW = sideBySide ? width - soundW - 16 : width;
        let soundH = this.soundHeight(instrument, soundW);
        let mixH = mixHeight(mixW);
        if (sideBySide) {
            let h = Mathf.max(soundH, mixH);
            this.drawSound(instrument, x0, y, soundW, h, tint);
            this.drawMix(instrument, x0 + soundW + 16, y, mixW, h, tint);
            y += h + 22;
        } else {
            this.drawSound(instrument, x0, y, soundW, soundH, tint);
            y += soundH + 16;
            this.drawMix(instrument, x0, y, mixW, mixH, tint);
            y += mixH + 22;
        }

        // Keyboard or pads take what height is left on screen.
        let scroll = p.offset(Area.main);
        let left = areaTop + this.viewH - pad - (y + scroll + 18);
        let areaH = left >= 120 ? Mathf.min(left, 260) : <f32>170;
        if (instrument instanceof DrumKit) {
            y += this.drawPads(x0, y, width, areaH, tint);
        } else {
            y += this.drawKeyboard(x0, y, width, areaH, tint);
        }
        return y;
    }

    drawTempo(x: f32, y: f32): void {
        this.p.stepper(x, y, 120, 32, formatFixed(this.studio.tempo.bpm, 0) + " bpm", Hit.tempo, 0);
    }

    drawPicker(i: i32, x: f32, y: f32, w: f32): void {
        let p = this.p;
        p.box(x, y, w, 46, 8, Ink.panel2);
        p.label(PICKER_NAMES[i].toUpperCase(), x + 10, y + 7, 9, Ink.faint, 0, true);
        p.label(this.pickerValue(i), x + 10, y + 21, 14, Ink.text);
        p.label("‹ ›", x + w - 10, y + 22, 12, Ink.muted, 2);
        p.region(x, y, w * 0.35, 46, Hit.picker, -(i + 1));
        p.region(x + w * 0.35, y, w * 0.65, 46, Hit.picker, i + 1);
    }

    soundColumns(width: f32): i32 {
        return width >= 500 ? 2 : 1;
    }

    soundHeight(instrument: Instrument, width: f32): f32 {
        let columns = this.soundColumns(width);
        let rows = (instrument.controls.length + columns - 1) / columns;
        let presets: f32 = instrument.presets.length > 0 ? TILE_H + 16 : 0;
        return 40 + presets + <f32>rows * 36 + 6;
    }

    drawSound(instrument: Instrument, x: f32, y: f32, w: f32, h: f32, tint: Color): void {
        let p = this.p;
        p.box(x, y, w, h, 12, Ink.panel);
        p.label("SOUND · " + instrument.presetName.toUpperCase(), x + 16, y + 12, 10,
                instrument.activePreset >= 0 ? Ink.faint : tint, 0, true);
        let controlsTop = y + 38;
        if (instrument.presets.length > 0) {
            this.drawPresets(instrument, x + 16, y + 34, w - 32, tint);
            controlsTop += TILE_H + 16;
        }
        let controls = instrument.controls;
        let columns = this.soundColumns(w);
        let colW = (w - 16 * <f32>(columns + 1)) / <f32>columns;
        let rows = (controls.length + columns - 1) / columns;
        for (let c = 0; c < controls.length; c++) {
            let control = controls[c];
            let col = c / rows;
            let row = c % rows;
            let cx = x + 16 + <f32>col * (colW + 16);
            let cy = controlsTop + <f32>row * 36;
            if (control.options != null) {
                let chipW = Mathf.min(160, colW * 0.55);
                p.label(control.name, cx, cy + 5, 12, Ink.muted);
                p.stepper(cx + colW - chipW, cy, chipW, 26, control.display, Hit.control, c);
            } else {
                p.slider(cx, cy, colW, control.name, control.display, control.normalized, Hit.control, c, false, tint);
            }
        }
    }

    // The presets as a row of tiles, scrolled sideways when they overflow.
    drawPresets(instrument: Instrument, x: f32, y: f32, w: f32, tint: Color): void {
        let p = this.p;
        let presets = instrument.presets;
        let total = <f32>presets.length * (TILE_W + GAP) - GAP;
        let scroll = p.scrollArea(Area.presets, x, y, w, TILE_H, true);
        p.extent(Area.presets, total, w);
        p.clip(x, y - 1, w, TILE_H + 2);
        for (let i = 0; i < presets.length; i++) {
            let tx = x + <f32>i * (TILE_W + GAP) - scroll;
            if (tx + TILE_W < x || tx > x + w) continue;
            let active = i == instrument.activePreset;
            p.box(tx, y, TILE_W, TILE_H, 10, active ? tint : Ink.panel2);
            if (!active) p.outline(tx, y, TILE_W, TILE_H, 10, Ink.line);
            p.label(presets[i].name, tx + 12, y + 10, 13, active ? Ink.bg : Ink.text);
            p.paragraph(presets[i].summary, tx + 12, y + 29, TILE_W - 24, 11, active ? 0xFF2A2E3F : Ink.muted);
            p.region(Mathf.max(x, tx), y, Mathf.min(tx + TILE_W, x + w) - Mathf.max(x, tx), TILE_H, Hit.preset, i);
        }
        p.unclip();
        // Fades hint that more tiles are off to the side.
        if (scroll > 0) p.box(x - 1, y, 14, TILE_H, 0, 0xC0161821);
        if (total - scroll > w + 1) p.box(x + w - 13, y, 14, TILE_H, 0, 0xC0161821);
    }

    drawMix(instrument: Instrument, x: f32, y: f32, w: f32, h: f32, tint: Color): void {
        let p = this.p;
        p.box(x, y, w, h, 12, Ink.panel);
        p.label("MIX", x + 16, y + 12, 10, Ink.faint, 0, true);
        let strip = instrument.mixer;
        p.button(x + w - 112, y + 6, 44, 24, "M", Hit.mute, 0, strip.mute, Ink.hot);
        p.button(x + w - 60, y + 6, 44, 24, "S", Hit.solo, 0, strip.solo, Ink.amber);
        let columns = mixColumns(w);
        let colW = (w - 16 * <f32>(columns + 1)) / <f32>columns;
        let rows = (MIX_NAMES.length + columns - 1) / columns;
        for (let m = 0; m < MIX_NAMES.length; m++) {
            let col = m / rows;
            let row = m % rows;
            let mx = x + 16 + <f32>col * (colW + 16);
            let my = y + 42 + <f32>row * 48;
            let field = MIX_FIELDS[m];
            let value = strip.values[field];
            p.slider(mx, my, colW, MIX_NAMES[m], mixText(field, value), mixFraction(m, value), Hit.mix, m, field == Mix.pan, tint);
        }
    }

    pickerValue(i: i32): string {
        let c = this.context;
        if (i == 0) return pitchClassName(c.root);
        if (i == 1) return c.octave.toString();
        if (i == 2) return pitchClassName(c.root) + qualitySuffix(c.quality);
        if (i == 3) return scaleTypeName(c.scaleType);
        if (i == 4) return c.degree.toString() + " · " + c.degreeNote().name;
        if (i == 5) return LENGTH_NAMES[this.lengthIndex];
        if (i == 6) return VELOCITY_NAMES[this.velocityIndex];
        return arpName(c.arp);
    }

    stepPicker(i: i32, delta: i32): void {
        let c = this.context;
        if (i == 0) c.root = <PitchClass>wrap(<i32>c.root + delta, 12);
        else if (i == 1) c.octave = max<i32>(1, min<i32>(7, c.octave + delta));
        else if (i == 2) {
            this.qualityIndex = wrap(this.qualityIndex + delta, QUALITIES.length);
            c.quality = QUALITIES[this.qualityIndex];
        } else if (i == 3) c.scaleType = <ScaleType>wrap(<i32>c.scaleType + delta, scaleTypeCount());
        else if (i == 4) c.degree = wrap(c.degree - 1 + delta, 8) + 1;
        else if (i == 5) {
            this.lengthIndex = wrap(this.lengthIndex + delta, LENGTHS.length);
            c.length = LENGTHS[this.lengthIndex];
        } else if (i == 6) {
            this.velocityIndex = wrap(this.velocityIndex + delta, VELOCITIES.length);
            c.velocity = VELOCITIES[this.velocityIndex];
        } else c.arp = <Arp>wrap(<i32>c.arp + delta, arpCount());
    }

    // Whole octaves that fit the width, centred on the context octave, plus
    // the closing C. Returns the height used.
    drawKeyboard(x0: f32, top: f32, width: f32, height: f32, tint: Color): f32 {
        let p = this.p;
        let octaves = max<i32>(1, min<i32>(5, <i32>Mathf.floor(width / (7 * 34))));
        let startOctave = max<i32>(0, this.context.octave - (octaves - 1) / 2);
        let first = (startOctave + 1) * 12;
        let keys = octaves * 12 + 1;
        let whites = octaves * 7 + 1;
        let keyW = width / <f32>whites;
        let y = top + 18;
        p.label("KEYBOARD", x0, top, 10, Ink.faint, 0, true);
        let range = "C" + startOctave.toString() + " – C" + (startOctave + octaves).toString();
        let hint = width >= 620 ? "A W S E D F T G Y H U J K · Z/X octave · space plays    " + range : range;
        p.label(hint, x0 + width, top, 10, Ink.faint, 2, true);
        let whiteIndex = 0;
        for (let k = 0; k < keys; k++) {
            let midi = first + k;
            if (isBlack(k % 12)) continue;
            let x = x0 + <f32>whiteIndex * keyW;
            p.box(x + 1, y, keyW - 2, height, 5, this.isHeld(midi) ? tint : 0xFFE9EBF2);
            if (k % 12 == 0 && keyW >= 22) {
                p.label("C" + (midi / 12 - 1).toString(), x + keyW * 0.5, y + height - 22, 10, 0xFF6A7088, 1, true);
            }
            p.region(x, y, keyW, height, Hit.key, midi);
            whiteIndex++;
        }
        whiteIndex = 0;
        for (let k = 0; k < keys; k++) {
            let midi = first + k;
            if (!isBlack(k % 12)) {
                whiteIndex++;
                continue;
            }
            let x = x0 + <f32>whiteIndex * keyW - keyW * 0.32;
            p.box(x, y, keyW * 0.64, height * 0.6, 4, this.isHeld(midi) ? tint : 0xFF20232E);
            p.region(x, y, keyW * 0.64, height * 0.6, Hit.key, midi);
        }
        return 18 + height;
    }

    // The fifteen pieces as a pad grid as wide as fits. Returns the height.
    drawPads(x0: f32, top: f32, width: f32, height: f32, tint: Color): f32 {
        let p = this.p;
        p.label("PADS", x0, top, 10, Ink.faint, 0, true);
        let fit = new Grid(x0, top + 18, width, Piece.count, 100, 8, 0, 0);
        let padH = Mathf.min(90, Mathf.max(56, (height - GAP * <f32>(fit.rows - 1)) / <f32>fit.rows));
        let grid = new Grid(x0, top + 18, width, Piece.count, 100, 8, padH, padH + GAP);
        for (let i = 0; i < Piece.count; i++) {
            let x = grid.cellX(i);
            let y = grid.cellY(i);
            let down = this.isHeld(48 + i);
            p.box(x, y, grid.cellW, padH, 10, down ? tint : Ink.panel2);
            p.outline(x, y, grid.cellW, padH, 10, Ink.line);
            p.label(pieceName(i), x + 12, y + padH - 26, 13, down ? Ink.bg : Ink.text);
            p.region(x, y, grid.cellW, padH, Hit.pad, i);
        }
        return 18 + grid.height;
    }

    isHeld(midi: i32): bool {
        for (let i = 0; i < this.held.length; i++) {
            if (this.held[i].midi == midi) return true;
        }
        return false;
    }

    // --- Input ------------------------------------------------------------------

    pointerDown(r: Region, at: Vector, pointer: f64): void {
        let instrument = this.instrument;
        let kind = r.kind;
        if (kind == Hit.instrument) {
            this.releaseAll();
            this.selected = r.index;
            this.drawerOpen = false;
            this.p.resetScroll(Area.main);
            this.p.resetScroll(Area.presets);
        } else if (kind == Hit.menu) {
            this.drawerOpen = true;
        } else if (kind == Hit.scrim) {
            this.drawerOpen = false;
        } else if (kind == Hit.preset) {
            this.pendingPreset = r.index;
            this.pressX = at.x;
            this.dragKind = Hit.presetScroll;
            this.dragLastX = at.x;
        } else if (kind == Hit.picker) {
            let picker = r.index < 0 ? -r.index - 1 : r.index - 1;
            this.stepPicker(picker, r.index < 0 ? -1 : 1);
        } else if (kind == Hit.action) {
            instrument.perform(r.index, this.context);
            this.flash[this.selected] = 0.25;
            this.lastAction = r.index;
        } else if (kind == Hit.control) {
            let control = instrument.controls[r.index];
            let options = control.options;
            if (options != null) {
                let back = at.x < r.x + r.w * 0.4;
                let next = <f64>wrap(<i32>Math.round(control.value) + (back ? -1 : 1), options.length);
                instrument.setControl(control, next);
            } else {
                this.beginDrag(Hit.control, r, at);
            }
        } else if (kind == Hit.mix) {
            this.beginDrag(Hit.mix, r, at);
        } else if (kind == Hit.mute) {
            instrument.mixer.mute = !instrument.mixer.mute;
        } else if (kind == Hit.solo) {
            instrument.mixer.solo = !instrument.mixer.solo;
        } else if (kind == Hit.key) {
            let held = new HeldKey();
            held.midi = r.index;
            held.pointer = pointer;
            held.id = instrument.pressKey(<f64>r.index, this.context.velocity);
            this.held.push(held);
            this.dragKind = Hit.key;
        } else if (kind == Hit.pad) {
            let held = new HeldKey();
            held.midi = 48 + r.index;
            held.pointer = pointer;
            (<DrumKit>instrument).hit(r.index, this.context.velocity);
            this.held.push(held);
            this.dragKind = Hit.pad;
        } else if (kind == Hit.tempo) {
            let back = at.x < r.x + r.w * 0.4;
            this.studio.tempo.bpm = Math.max(40, Math.min(220, this.studio.tempo.bpm + (back ? -5 : 5)));
        }
    }

    beginDrag(kind: i32, r: Region, at: Vector): void {
        this.dragKind = kind;
        this.dragIndex = r.index;
        this.dragX = r.x + 6;
        this.dragW = r.w - 12;
        this.applyDrag(at);
    }

    applyDrag(at: Vector): void {
        if (this.dragKind == Hit.presetScroll) {
            if (Mathf.abs(at.x - this.pressX) > 6) this.pendingPreset = -1;
            this.p.scrollBy(Area.presets, -(at.x - this.dragLastX));
            this.dragLastX = at.x;
            return;
        }
        let t = <f64>Mathf.min(1, Mathf.max(0, (at.x - this.dragX) / this.dragW));
        let instrument = this.instrument;
        if (this.dragKind == Hit.control) {
            let control = instrument.controls[this.dragIndex];
            instrument.setControl(control, control.min + (control.max - control.min) * t);
        } else if (this.dragKind == Hit.mix) {
            let m = this.dragIndex;
            instrument.mixer.setField(MIX_FIELDS[m], mixValue(m, t));
        }
    }

    // True while a held pointer plays keys, so moves need hit testing.
    wantsHover(): bool {
        return this.dragKind == Hit.key || this.dragKind == Hit.pad;
    }

    // Returns true while the view owns the drag.
    pointerMove(at: Vector, pointer: f64, under: Region?): bool {
        if (this.dragKind == Hit.key || this.dragKind == Hit.pad) {
            this.slideTo(at, pointer, under);
            return true;
        }
        if (this.dragKind != 0) {
            this.applyDrag(at);
            return true;
        }
        return false;
    }

    // A held pointer sliding over the keys (or pads) plays each one it
    // reaches, releasing the one it leaves.
    slideTo(at: Vector, pointer: f64, r: Region?): void {
        let midi = -1;
        let piece = -1;
        if (r != null && r.kind == Hit.key) midi = r.index;
        if (r != null && r.kind == Hit.pad) {
            piece = r.index;
            midi = 48 + r.index;
        }
        let current = -1;
        for (let i = 0; i < this.held.length; i++) {
            if (this.held[i].pointer == pointer) current = this.held[i].midi;
        }
        if (midi == current) return;
        this.releasePointer(pointer);
        if (midi < 0) return;
        let held = new HeldKey();
        held.midi = midi;
        held.pointer = pointer;
        if (piece >= 0) {
            (<DrumKit>this.instrument).hit(piece, this.context.velocity);
        } else {
            held.id = this.instrument.pressKey(<f64>midi, this.context.velocity);
        }
        this.held.push(held);
    }

    pointerUp(pointer: f64): void {
        if (this.pendingPreset >= 0) {
            this.instrument.applyPreset(this.pendingPreset);
            this.pendingPreset = -1;
        }
        this.dragKind = 0;
        this.releasePointer(pointer);
    }

    cancel(pointer: f64): void {
        this.pendingPreset = -1;
        this.dragKind = 0;
        this.releasePointer(pointer);
    }

    // The computer keyboard: piano keys, Z/X octave, space plays the first
    // action.
    keyboardEvent(event: KeyboardEvent): bool {
        if (event.meta || event.control) return false;
        let code = <i32>event.key;
        let down = event.phase == "down";
        let up = event.phase == "up";
        if (event.phase == "repeat") return true;
        if (down && (code == 90 || code == 88)) {
            this.stepPicker(1, code == 90 ? -1 : 1);
            return true;
        }
        if (down && code == 32) {
            this.instrument.perform(0, this.context);
            return true;
        }
        let index = -1;
        for (let i = 0; i < PIANO_KEYS.length; i++) {
            if (PIANO_KEYS[i] == code) index = i;
        }
        if (index < 0) return false;
        let pointer = -1 - <f64>code;
        if (down) {
            let instrument = this.instrument;
            let held = new HeldKey();
            held.midi = (this.context.octave + 1) * 12 + index;
            held.pointer = pointer;
            if (instrument instanceof DrumKit) {
                held.midi = 48 + index % Piece.count;
                (<DrumKit>instrument).hit(index % Piece.count, this.context.velocity);
            } else {
                held.id = instrument.pressKey(<f64>held.midi, this.context.velocity);
            }
            this.held.push(held);
        } else if (up) {
            this.releasePointer(pointer);
        }
        return true;
    }

    releasePointer(pointer: f64): void {
        let kept = new Array<HeldKey>();
        for (let i = 0; i < this.held.length; i++) {
            let held = this.held[i];
            if (held.pointer == pointer) {
                if (held.id >= 0) this.instrument.release(held.id);
            } else {
                kept.push(held);
            }
        }
        this.held = kept;
    }

    releaseAll(): void {
        for (let i = 0; i < this.held.length; i++) {
            if (this.held[i].id >= 0) this.instrument.release(this.held[i].id);
        }
        this.held = new Array<HeldKey>();
    }
}

export function isBlack(pc: i32): bool {
    return pc == 1 || pc == 3 || pc == 6 || pc == 8 || pc == 10;
}

export function wrap(value: i32, count: i32): i32 {
    return ((value % count) + count) % count;
}

export function modelName(model: i32): string {
    if (model == 0) return "SUBTRACTIVE";
    if (model == 1) return "FM";
    if (model == 2) return "PLUCKED STRING";
    if (model == 3) return "TONEWHEEL";
    if (model == 4) return "MODAL";
    return "DRUM SYNTH";
}

export function panText(value: f64): string {
    if (Math.abs(value) < 0.01) return "C";
    return (value < 0 ? "L" : "R") + formatFixed(Math.abs(value) * 100, 0);
}

export function mixText(field: i32, value: f64): string {
    if (field == Mix.lowpass) return value >= 19999 ? "open" : formatFixed(value, 0) + " Hz";
    if (field == Mix.highpass) return value <= 21 ? "open" : formatFixed(value, 0) + " Hz";
    if (field == Mix.pan) return panText(value);
    if (field == Mix.mute) return value > 0.5 ? "on" : "off";
    return formatFixed(value, 2);
}

function mixColumns(width: f32): i32 {
    return width >= 330 ? 2 : 1;
}

function mixHeight(width: f32): f32 {
    let columns = mixColumns(width);
    let rows = (MIX_NAMES.length + columns - 1) / columns;
    return 42 + <f32>rows * 48;
}

// Slider position of a mixer value; the low pass is logarithmic.
function mixFraction(m: i32, value: f64): f64 {
    let lo = MIX_MIN[m];
    let hi = MIX_MAX[m];
    if (MIX_FIELDS[m] == Mix.lowpass) return Math.log(value / lo) / Math.log(hi / lo);
    return (value - lo) / (hi - lo);
}

function mixValue(m: i32, t: f64): f64 {
    let lo = MIX_MIN[m];
    let hi = MIX_MAX[m];
    if (MIX_FIELDS[m] == Mix.lowpass) return lo * Math.pow(hi / lo, t);
    return lo + (hi - lo) * t;
}
