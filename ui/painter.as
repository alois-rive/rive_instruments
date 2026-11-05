// Immediate-mode drawing for the lab: one pass lays the screen out, painting
// when a renderer is set and always recording hit regions and scroll areas,
// so a click is hit tested against exactly what was drawn.

import { Renderer } from "rive/renderer";
import { Path } from "rive/path";
import { Paint, PaintStyle } from "rive/paint";
import { Color } from "rive/color";
import { Vector } from "rive/vector";
import { Mat2D } from "rive/mat2d";
import { Font, Text, TextRunStyle, TextSizing } from "rive/text";

export const GAP: f32 = 8;

export namespace Ink {
    export const bg: Color = 0xFF0E0F13;
    export const panel: Color = 0xFF161821;
    export const panel2: Color = 0xFF1E2130;
    export const line: Color = 0xFF2A2E3F;
    export const text: Color = 0xFFE8EAF2;
    export const muted: Color = 0xFF8A90A6;
    export const faint: Color = 0xFF555B70;
    export const accent: Color = 0xFF7C8CFF;
    export const mint: Color = 0xFF3DDBB0;
    export const hot: Color = 0xFFFF6B6B;
    export const amber: Color = 0xFFFFB547;
    export const scrim: Color = 0xB0000000;
    export const rail: Color = 0xFF0A0B0E;
}

export const FAMILIES: StaticArray<string> = ["Keys", "Mallets", "Plucked", "Bass", "Bowed", "Synth", "Winds", "Drums"];
export const FAMILY_COLORS: StaticArray<Color> = [
    0xFFFFB547, 0xFF3DDBB0, 0xFFF59E8B, 0xFF7C8CFF, 0xFFC792EA, 0xFF4FC3F7, 0xFFA3D977, 0xFFFF6B6B,
];

export function familyColor(family: string): Color {
    for (let f = 0; f < FAMILIES.length; f++) {
        if (FAMILIES[f] == family) return FAMILY_COLORS[f];
    }
    return Ink.accent;
}

// A region that scrolls when dragged; `index` is the scroll area's id.
export const HIT_SCROLL: i32 = 1000;

export class Region {
    x: f32 = 0;
    y: f32 = 0;
    w: f32 = 0;
    h: f32 = 0;
    kind: i32 = 0;
    index: i32 = 0;
    // A second index, for regions inside a list (a key of a track, say).
    index2: i32 = 0;

    contains(p: Vector): bool {
        return p.x >= this.x && p.x < this.x + this.w && p.y >= this.y && p.y < this.y + this.h;
    }
}

export class ScrollArea {
    id: i32 = 0;
    x: f32 = 0;
    y: f32 = 0;
    w: f32 = 0;
    h: f32 = 0;
    horizontal: bool = false;
}

// Places fixed-size items left to right, wrapping onto new rows.
export class Flow {
    x0: f32;
    x1: f32;
    x: f32;
    y: f32;
    rowHeight: f32 = 0;

    constructor(x0: f32, x1: f32, y: f32) {
        this.x0 = x0;
        this.x1 = x1;
        this.x = x0;
        this.y = y;
    }

    place(w: f32, h: f32): Vector {
        if (this.x > this.x0 && this.x + w > this.x1) {
            this.x = this.x0;
            this.y += this.rowHeight + GAP;
            this.rowHeight = 0;
        }
        let at = Vector.xy(this.x, this.y);
        this.x += w + GAP;
        this.rowHeight = Mathf.max(this.rowHeight, h);
        return at;
    }

    get bottom(): f32 {
        return this.y + this.rowHeight;
    }
}

// An even grid of `count` cells, as many columns as fit `minCell` wide.
export class Grid {
    x: f32;
    y: f32;
    columns: i32;
    cellW: f32;
    cellH: f32;
    stepY: f32;
    rows: i32;

    // `even` keeps rows full: the column count divides `count` when it can.
    constructor(x: f32, y: f32, width: f32, count: i32, minCell: f32, maxColumns: i32, cellH: f32, stepY: f32,
                even: bool = false) {
        this.x = x;
        this.y = y;
        let fit = <i32>Mathf.floor((width + GAP) / (minCell + GAP));
        let columns = max<i32>(1, min<i32>(maxColumns, fit));
        if (even) {
            while (columns > 1 && count % columns != 0) columns--;
        }
        this.columns = columns;
        this.cellW = (width - GAP * <f32>(this.columns - 1)) / <f32>this.columns;
        this.cellH = cellH;
        this.stepY = stepY;
        this.rows = (count + this.columns - 1) / this.columns;
    }

    cellX(i: i32): f32 {
        return this.x + <f32>(i % this.columns) * (this.cellW + GAP);
    }

    cellY(i: i32): f32 {
        return this.y + <f32>(i / this.columns) * this.stepY;
    }

    get height(): f32 {
        return this.rows > 0 ? <f32>(this.rows - 1) * this.stepY + this.cellH : 0;
    }
}

export class Painter {
    font: Font? = null;
    mono: Font? = null;
    // Set only while drawing: a layout pass without it records regions only.
    renderer: Renderer? = null;
    texts: Map<string, Text> = new Map<string, Text>();
    paths: Array<Path> = new Array<Path>();
    pathCount: i32 = 0;
    paints: Map<u32, Paint> = new Map<u32, Paint>();
    strokes: Map<string, Paint> = new Map<string, Paint>();
    regions: Array<Region> = new Array<Region>();
    areas: Array<ScrollArea> = new Array<ScrollArea>();
    scrolls: Map<i32, f32> = new Map<i32, f32>();
    scrollMax: Map<i32, f32> = new Map<i32, f32>();

    begin(): void {
        this.pathCount = 0;
        this.regions = new Array<Region>();
        this.areas = new Array<ScrollArea>();
    }

    get drawing(): bool {
        return this.renderer != null;
    }

    nextPath(): Path {
        if (this.pathCount >= this.paths.length) this.paths.push(new Path());
        let path = this.paths[this.pathCount++];
        path.reset();
        return path;
    }

    fill(color: Color): Paint {
        let key = <u32>color;
        if (!this.paints.has(key)) {
            let paint = new Paint();
            paint.color = color;
            this.paints.set(key, paint);
        }
        return this.paints.get(key);
    }

    stroke(color: Color, thickness: f32 = 1): Paint {
        let key = (<u32>color).toString() + ":" + thickness.toString();
        if (!this.strokes.has(key)) {
            let paint = new Paint();
            paint.style = PaintStyle.stroke;
            paint.thickness = thickness;
            paint.color = color;
            this.strokes.set(key, paint);
        }
        return this.strokes.get(key);
    }

    roundRect(x: f32, y: f32, w: f32, h: f32, r: f32): Path {
        let path = this.nextPath();
        let rr = Mathf.min(r, Mathf.min(w, h) * 0.5);
        let k: f32 = 0.5523 * rr;
        path.moveTo(Vector.xy(x + rr, y));
        path.lineTo(Vector.xy(x + w - rr, y));
        path.cubicTo(Vector.xy(x + w - rr + k, y), Vector.xy(x + w, y + rr - k), Vector.xy(x + w, y + rr));
        path.lineTo(Vector.xy(x + w, y + h - rr));
        path.cubicTo(Vector.xy(x + w, y + h - rr + k), Vector.xy(x + w - rr + k, y + h), Vector.xy(x + w - rr, y + h));
        path.lineTo(Vector.xy(x + rr, y + h));
        path.cubicTo(Vector.xy(x + rr - k, y + h), Vector.xy(x, y + h - rr + k), Vector.xy(x, y + h - rr));
        path.lineTo(Vector.xy(x, y + rr));
        path.cubicTo(Vector.xy(x, y + rr - k), Vector.xy(x + rr - k, y), Vector.xy(x + rr, y));
        path.close();
        return path;
    }

    box(x: f32, y: f32, w: f32, h: f32, r: f32, color: Color): void {
        let renderer = this.renderer;
        if (renderer == null || w <= 0 || h <= 0) return;
        renderer.drawPath(this.roundRect(x, y, w, h, r), this.fill(color));
    }

    outline(x: f32, y: f32, w: f32, h: f32, r: f32, color: Color, thickness: f32 = 1): void {
        let renderer = this.renderer;
        if (renderer == null) return;
        renderer.drawPath(this.roundRect(x + 0.5, y + 0.5, w - 1, h - 1, r), this.stroke(color, thickness));
    }

    circle(cx: f32, cy: f32, radius: f32, color: Color): void {
        this.box(cx - radius, cy - radius, radius * 2, radius * 2, radius, color);
    }

    // A diamond (keyframe marker) centred on cx, cy.
    diamond(cx: f32, cy: f32, radius: f32, color: Color): void {
        let renderer = this.renderer;
        if (renderer == null) return;
        let path = this.nextPath();
        path.moveTo(Vector.xy(cx, cy - radius));
        path.lineTo(Vector.xy(cx + radius, cy));
        path.lineTo(Vector.xy(cx, cy + radius));
        path.lineTo(Vector.xy(cx - radius, cy));
        path.close();
        renderer.drawPath(path, this.fill(color));
    }

    // A small triangle pointing right, or down when `open`.
    chevron(x: f32, y: f32, open: bool, color: Color): void {
        let renderer = this.renderer;
        if (renderer == null) return;
        let path = this.nextPath();
        if (open) {
            path.moveTo(Vector.xy(x, y + 2));
            path.lineTo(Vector.xy(x + 8, y + 2));
            path.lineTo(Vector.xy(x + 4, y + 7));
        } else {
            path.moveTo(Vector.xy(x + 2, y));
            path.lineTo(Vector.xy(x + 7, y + 4));
            path.lineTo(Vector.xy(x + 2, y + 8));
        }
        path.close();
        renderer.drawPath(path, this.fill(color));
    }

    // A chain link, for data bindings.
    link(x: f32, y: f32, color: Color): void {
        this.outline(x, y + 2, 8, 6, 3, color, 1.5);
        this.outline(x + 5, y + 2, 8, 6, 3, color, 1.5);
    }

    // View model type glyphs: 0 number (#), 1 boolean (pill), 2 trigger (bolt).
    typeIcon(type: i32, x: f32, y: f32, color: Color): void {
        if (type == 0) {
            this.label("#", x, y - 2, 12, color);
        } else if (type == 1) {
            this.outline(x, y + 1, 13, 8, 4, color, 1.5);
            this.circle(x + 9, y + 5, 2.5, color);
        } else {
            // A target: a trigger is a moment, not a value.
            this.outline(x, y - 1, 12, 12, 6, color, 1.5);
            this.circle(x + 6, y + 5, 2.5, color);
        }
    }

    // A state machine glyph: two states and a transition.
    graphIcon(x: f32, y: f32, color: Color): void {
        this.box(x, y, 6, 5, 1.5, color);
        this.box(x + 8, y + 6, 6, 5, 1.5, color);
        this.line(x + 4, y + 5, x + 9, y + 7, color, 1.5);
    }

    // A loop glyph (circle with a gap) or a one-shot arrow.
    loopIcon(x: f32, y: f32, loop: bool, color: Color): void {
        if (loop) {
            this.outline(x, y, 11, 11, 5.5, color, 1.5);
            this.box(x + 7, y - 1, 5, 4, 0, 0xFF282828);
        } else {
            this.arrow(x, y + 5, x + 11, y + 5, color, 1.5);
        }
    }

    line(x0: f32, y0: f32, x1: f32, y1: f32, color: Color, thickness: f32 = 1): void {
        let renderer = this.renderer;
        if (renderer == null) return;
        let path = this.nextPath();
        path.moveTo(Vector.xy(x0, y0));
        path.lineTo(Vector.xy(x1, y1));
        renderer.drawPath(path, this.stroke(color, thickness));
    }

    // A line with an arrowhead at its end.
    arrow(x0: f32, y0: f32, x1: f32, y1: f32, color: Color, thickness: f32 = 2): void {
        this.line(x0, y0, x1, y1, color, thickness);
        let renderer = this.renderer;
        if (renderer == null) return;
        let dx = x1 - x0;
        let dy = y1 - y0;
        let len = Mathf.max(1, Mathf.sqrt(dx * dx + dy * dy));
        let ux = dx / len;
        let uy = dy / len;
        let size: f32 = 9;
        let path = this.nextPath();
        path.moveTo(Vector.xy(x1, y1));
        path.lineTo(Vector.xy(x1 - ux * size - uy * size * 0.5, y1 - uy * size + ux * size * 0.5));
        path.lineTo(Vector.xy(x1 - ux * size + uy * size * 0.5, y1 - uy * size - ux * size * 0.5));
        path.close();
        renderer.drawPath(path, this.fill(color));
    }

    clip(x: f32, y: f32, w: f32, h: f32): void {
        let renderer = this.renderer;
        if (renderer == null) return;
        renderer.save();
        let path = this.nextPath();
        path.moveTo(Vector.xy(x, y));
        path.lineTo(Vector.xy(x + w, y));
        path.lineTo(Vector.xy(x + w, y + h));
        path.lineTo(Vector.xy(x, y + h));
        path.close();
        renderer.clipPath(path);
    }

    unclip(): void {
        let renderer = this.renderer;
        if (renderer != null) renderer.restore();
    }

    // A cached shaped text; `wrap` > 0 wraps it at that width.
    textOf(content: string, size: f32, color: Color, mono: bool, wrap: f32 = 0): Text? {
        let key = (mono ? "m" : "s") + size.toString() + ":" + (<u32>color).toString() + ":" +
            wrap.toString() + ":" + content;
        if (this.texts.has(key)) return this.texts.get(key);
        let font = mono ? this.mono : this.font;
        if (font == null) font = this.font;
        if (font == null) return null;
        if (this.texts.size > 1500) this.texts.clear();
        let style = new TextRunStyle(font);
        style.size = size;
        style.foregroundColor = color;
        let paint = new Paint();
        paint.color = color;
        style.paint = paint;
        let text = new Text();
        text.append(content, style);
        if (wrap > 0) {
            text.sizing = TextSizing.autoHeight;
            text.maxWidth = wrap;
        }
        this.texts.set(key, text);
        return text;
    }

    // Measured in the layout pass too, so layout never depends on drawing.
    textWidth(content: string, size: f32, mono: bool = false): f32 {
        let text = this.textOf(content, size, Ink.text, mono);
        if (text == null) return <f32>content.length * size * 0.55;
        let bounds = text.bounds();
        return bounds.v1.x - bounds.v0.x;
    }

    // Text with its top-left (align 0), top-centre (1) or top-right (2) at
    // x, y.
    label(content: string, x: f32, y: f32, size: f32, color: Color, align: i32 = 0, mono: bool = false): void {
        let renderer = this.renderer;
        if (renderer == null || content.length == 0) return;
        let text = this.textOf(content, size, color, mono);
        if (text == null) return;
        let bounds = text.bounds();
        let width = bounds.v1.x - bounds.v0.x;
        let dx = align == 1 ? -width * 0.5 : align == 2 ? -width : <f32>0;
        renderer.save();
        renderer.transform(Mat2D.withTranslation(x + dx - bounds.v0.x, y));
        text.draw(renderer);
        renderer.restore();
    }

    // Text wrapped at `width`; returns its height.
    paragraph(content: string, x: f32, y: f32, width: f32, size: f32, color: Color): f32 {
        let text = this.textOf(content, size, color, false, Mathf.max(40, width));
        if (text == null) return size * 1.3;
        let bounds = text.bounds();
        let renderer = this.renderer;
        if (renderer != null) {
            renderer.save();
            renderer.transform(Mat2D.withTranslation(x, y));
            text.draw(renderer);
            renderer.restore();
        }
        return bounds.v1.y - bounds.v0.y;
    }

    region(x: f32, y: f32, w: f32, h: f32, kind: i32, index: i32, index2: i32 = 0): void {
        let r = new Region();
        r.x = x;
        r.y = y;
        r.w = w;
        r.h = h;
        r.kind = kind;
        r.index = index;
        r.index2 = index2;
        this.regions.push(r);
    }

    // The last region added under the point.
    find(p: Vector): Region? {
        for (let i = this.regions.length - 1; i >= 0; i--) {
            if (this.regions[i].contains(p)) return this.regions[i];
        }
        return null;
    }

    // Removes regions of `kind` outside a rectangle (rows scrolled out of a
    // clipped list).
    dropOutside(x: f32, y: f32, w: f32, h: f32, kind: i32): void {
        let kept = new Array<Region>();
        for (let i = 0; i < this.regions.length; i++) {
            let r = this.regions[i];
            let inside = r.y + r.h > y && r.y < y + h && r.x < x + w && r.x + r.w > x;
            if (r.kind != kind || inside) kept.push(r);
        }
        this.regions = kept;
    }

    // --- Scrolling ----------------------------------------------------------

    // Declares a scroll area (wheel and drag scroll it) and returns its
    // current offset. Call `extent` once its content is laid out.
    scrollArea(id: i32, x: f32, y: f32, w: f32, h: f32, horizontal: bool = false): f32 {
        let area = new ScrollArea();
        area.id = id;
        area.x = x;
        area.y = y;
        area.w = w;
        area.h = h;
        area.horizontal = horizontal;
        this.areas.push(area);
        this.region(x, y, w, h, HIT_SCROLL, id);
        return this.offset(id);
    }

    offset(id: i32): f32 {
        let s = this.scrolls.has(id) ? this.scrolls.get(id) : <f32>0;
        let m = this.scrollMax.has(id) ? this.scrollMax.get(id) : <f32>0;
        let clamped = Mathf.max(0, Mathf.min(s, m));
        this.scrolls.set(id, clamped);
        return clamped;
    }

    // How much content an area holds beyond its viewport.
    extent(id: i32, content: f32, viewport: f32): void {
        this.scrollMax.set(id, Mathf.max(0, content - viewport));
    }

    scrollBy(id: i32, delta: f32): void {
        let s = this.scrolls.has(id) ? this.scrolls.get(id) : <f32>0;
        this.scrolls.set(id, s + delta);
        this.offset(id);
    }

    resetScroll(id: i32): void {
        this.scrolls.set(id, 0);
    }

    // The innermost scroll area under a point, or null.
    areaAt(p: Vector): ScrollArea? {
        for (let i = this.areas.length - 1; i >= 0; i--) {
            let a = this.areas[i];
            if (p.x >= a.x && p.x < a.x + a.w && p.y >= a.y && p.y < a.y + a.h) return a;
        }
        return null;
    }

    isHorizontal(id: i32): bool {
        for (let i = 0; i < this.areas.length; i++) {
            if (this.areas[i].id == id) return this.areas[i].horizontal;
        }
        return false;
    }

    // --- Widgets ------------------------------------------------------------

    button(x: f32, y: f32, w: f32, h: f32, title: string, kind: i32, index: i32,
           active: bool = false, tint: Color = Ink.accent, index2: i32 = 0): void {
        this.box(x, y, w, h, 8, active ? tint : Ink.panel2);
        if (!active) this.outline(x, y, w, h, 8, Ink.line);
        let size: f32 = h < 28 ? 12 : 13;
        this.label(title, x + w * 0.5, y + h * 0.5 - size * 0.62, size, active ? Ink.bg : Ink.text, 1);
        this.region(x, y, w, h, kind, index, index2);
    }

    // A labelled slider; its region spans the row.
    slider(x: f32, y: f32, w: f32, title: string, value: string, t: f64,
           kind: i32, index: i32, bipolar: bool = false, tint: Color = Ink.accent, index2: i32 = 0): void {
        let fraction = <f32>Math.min(1, Math.max(0, t));
        this.label(title, x, y, 12, Ink.muted);
        this.label(value, x + w, y, 12, Ink.text, 2, true);
        let ty = y + 21;
        this.box(x, ty, w, 6, 3, Ink.line);
        if (bipolar) {
            let mid = x + w * 0.5;
            let at = x + w * fraction;
            this.box(Mathf.min(mid, at), ty, Mathf.abs(at - mid), 6, 3, tint);
        } else {
            this.box(x, ty, w * fraction, 6, 3, tint);
        }
        this.circle(x + w * fraction, ty + 3, 7, Ink.text);
        this.region(x - 6, y, w + 12, 34, kind, index, index2);
    }

    // A "‹ value ›" stepper; the left 40% steps back.
    stepper(x: f32, y: f32, w: f32, h: f32, value: string, kind: i32, index: i32, index2: i32 = 0): void {
        this.box(x, y, w, h, 6, Ink.panel2);
        this.label("‹", x + 10, y + h * 0.5 - 9, 14, Ink.muted);
        this.label(value, x + w * 0.5, y + h * 0.5 - 8, 12, Ink.text, 1);
        this.label("›", x + w - 10, y + h * 0.5 - 9, 14, Ink.muted, 2);
        this.region(x, y, w, h, kind, index, index2);
    }

    // A small toggle switch.
    toggle(x: f32, y: f32, on: bool, kind: i32, index: i32, tint: Color = Ink.accent, index2: i32 = 0): void {
        this.box(x, y, 34, 18, 9, on ? tint : Ink.line);
        this.circle(on ? x + 25 : x + 9, y + 9, 6, Ink.text);
        this.region(x - 4, y - 4, 42, 26, kind, index, index2);
    }

    // A panel with a title strip; returns the top of its content.
    panel(x: f32, y: f32, w: f32, h: f32, title: string): f32 {
        this.box(x, y, w, h, 10, Ink.panel);
        this.label(title, x + 14, y + 11, 10, Ink.faint, 0, true);
        return y + 32;
    }

    // A one-line text field. Shows a caret while `editing`.
    field(x: f32, y: f32, w: f32, h: f32, value: string, editing: bool, kind: i32, index: i32): void {
        this.box(x, y, w, h, 6, editing ? Ink.bg : Ink.panel2);
        this.outline(x, y, w, h, 6, editing ? Ink.accent : Ink.line);
        this.label(value, x + 10, y + h * 0.5 - 8, 13, Ink.text);
        if (editing) {
            let caret = x + 10 + this.textWidth(value, 13) + 1;
            this.box(caret, y + 6, 1.5, h - 12, 0, Ink.accent);
        }
        this.region(x, y, w, h, kind, index);
    }
}
