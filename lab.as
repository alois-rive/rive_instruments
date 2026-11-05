// The app: a rail on the left switches between Compose (Rive's editor
// model, producing sound) and Instruments (the instrument lab). The rail
// also shows the output meter.
//
// Layout is responsive and reflows to the window; windows larger than
// 1440 × 900 zoom in up to 1.4x so text stays readable.

import { Layout, Context } from "rive/host";
import { Renderer } from "rive/renderer";
import { Vector } from "rive/vector";
import { Mat2D } from "rive/mat2d";
import { KeyboardEvent, PointerEvent, ScrollEvent, TextInput } from "rive/events";
import { Painter, Region, Ink, HIT_SCROLL } from "./ui/painter";
import { InstrumentsView } from "./ui/instruments_view";
import { ComposeView } from "./ui/compose_view";
import { Studio } from "./studio/studio";
import { Band } from "./instruments/catalog";
import { buildDemoScene } from "./compose/demo";

const DESIGN_W: f32 = 1440;
const DESIGN_H: f32 = 900;
// Below this width (in layout units) views switch to their narrow layout.
const NARROW: f32 = 860;
const HIT_TAB: i32 = 900;

export class Lab extends Layout {
    studio: Studio = new Studio();
    painter: Painter = new Painter();
    instruments: InstrumentsView? = null;
    compose: ComposeView? = null;
    // 0 Compose, 1 Instruments.
    tab: i32 = 0;
    width: f32 = DESIGN_W;
    height: f32 = DESIGN_H;
    zoom: f32 = 1;
    viewW: f32 = DESIGN_W;
    viewH: f32 = DESIGN_H;
    scrollDrag: i32 = -1;
    lastX: f32 = 0;
    lastY: f32 = 0;

    override init(context: Context): bool {
        this.painter.font = context.font("Inter");
        this.painter.mono = context.font("IoskeleyMono-Regular");
        if (this.instruments == null) {
            let band = new Band(this.studio);
            this.instruments = new InstrumentsView(this.painter, this.studio, band);
            this.compose = new ComposeView(this.painter, this.studio, buildDemoScene(this.studio));
        }
        return true;
    }

    override dispose(): void {
        this.studio.stop();
    }

    override resize(width: f64, height: f64, scale: f64): void {
        this.width = Mathf.max(1, <f32>width);
        this.height = Mathf.max(1, <f32>height);
        this.zoom = Mathf.min(1.4, Mathf.max(1, Mathf.min(this.width / DESIGN_W, this.height / DESIGN_H)));
        this.viewW = this.width / this.zoom;
        this.viewH = this.height / this.zoom;
    }

    override advance(seconds: f64): bool {
        // Started here rather than in init: the engine's first start loads
        // its module, which can take most of a call's time budget.
        this.studio.start();
        this.studio.update();
        this.compose!.advance(seconds);
        this.instruments!.advance(seconds);
        // What the compose player set this frame goes out now.
        this.studio.flush();
        return true;
    }

    get railW(): f32 {
        return this.viewW < NARROW ? 56 : 72;
    }

    override draw(renderer: Renderer): void {
        renderer.save();
        renderer.transform(Mat2D.withUniformScale(this.zoom));
        this.painter.renderer = renderer;
        this.layout();
        this.painter.renderer = null;
        renderer.restore();
    }

    layout(): void {
        let p = this.painter;
        p.begin();
        let W = this.viewW;
        let H = this.viewH;
        p.box(0, 0, W, H, 0, Ink.bg);
        let rail = this.railW;
        let narrow = W - rail < NARROW;
        if (this.tab == 0) this.compose!.layout(rail, 0, W - rail, H, narrow);
        else this.instruments!.layout(rail, 0, W - rail, H, narrow);
        this.drawRail(rail, H);
    }

    drawRail(w: f32, H: f32): void {
        let p = this.painter;
        p.box(0, 0, w, H, 0, Ink.rail);
        p.box(w - 1, 0, 1, H, 0, Ink.line);
        p.label("RIVE", w * 0.5, 16, 10, Ink.accent, 1, true);
        let names = ["Compose", "Instruments"];
        for (let i = 0; i < 2; i++) {
            let y = 46 + <f32>i * 70;
            let active = this.tab == i;
            if (active) p.box(6, y, w - 12, 60, 10, Ink.panel2);
            if (active) p.box(0, y + 14, 3, 32, 1.5, Ink.accent);
            let ink = active ? Ink.text : Ink.muted;
            let cx = w * 0.5;
            if (i == 0) {
                // Timeline tracks with keyframes.
                for (let r = 0; r < 3; r++) {
                    let ry = y + 14 + <f32>r * 7;
                    p.box(cx - 12, ry, 24, 2, 1, ink);
                    p.diamond(cx - 6 + <f32>(r * 6), ry + 1, 3, active ? Ink.accent : ink);
                }
            } else {
                // Piano keys.
                for (let k = 0; k < 4; k++) p.box(cx - 12 + <f32>k * 6.5, y + 12, 5.5, 20, 1, ink);
                for (let k = 0; k < 2; k++) p.box(cx - 8 + <f32>k * 13, y + 12, 3.5, 11, 1, Ink.rail);
            }
            if (w >= 64) p.label(names[i], cx, y + 40, 10, ink, 1);
            p.region(4, y, w - 8, 60, HIT_TAB, i);
        }
        // The output meter.
        let status = this.studio.status;
        let mh = Mathf.min(160, H * 0.25);
        let my = H - mh - 30;
        for (let c = 0; c < 2; c++) {
            let x = w * 0.5 - 7 + <f32>c * 9;
            let level = Mathf.min(1, c == 0 ? status.peakLeft : status.peakRight);
            p.box(x, my, 5, mh, 2.5, Ink.line);
            p.box(x, my + mh * (1 - level), 5, mh * level, 2.5, level > 0.95 ? Ink.hot : Ink.mint);
        }
        p.label("OUT", w * 0.5, H - 22, 9, Ink.faint, 1, true);
    }

    // --- Input --------------------------------------------------------------------

    toLocal(position: Vector): Vector {
        return Vector.xy(position.x / this.zoom, position.y / this.zoom);
    }

    hitAt(at: Vector): Region? {
        this.painter.renderer = null;
        this.layout();
        return this.painter.find(at);
    }

    override pointerDown(event: PointerEvent): void {
        event.hit();
        let at = this.toLocal(event.position);
        let r = this.hitAt(at);
        if (r == null) return;
        if (r.kind == HIT_TAB) {
            this.tab = r.index;
            return;
        }
        if (r.kind == HIT_SCROLL) {
            this.scrollDrag = r.index;
            this.lastX = at.x;
            this.lastY = at.y;
            return;
        }
        if (this.tab == 0) this.compose!.pointerDown(r, at, event.id);
        else this.instruments!.pointerDown(r, at, event.id);
    }

    override pointerMove(event: PointerEvent): void {
        let at = this.toLocal(event.position);
        if (this.scrollDrag >= 0) {
            let id = this.scrollDrag;
            let delta = this.painter.isHorizontal(id) ? at.x - this.lastX : at.y - this.lastY;
            this.painter.scrollBy(id, -delta);
            this.lastX = at.x;
            this.lastY = at.y;
            event.hit();
            return;
        }
        if (this.tab == 0) {
            if (this.compose!.pointerMove(at, event.id, null)) event.hit();
        } else {
            let instruments = this.instruments!;
            let under = instruments.wantsHover() ? this.hitAt(at) : null;
            if (instruments.pointerMove(at, event.id, under)) event.hit();
        }
    }

    override pointerUp(event: PointerEvent): void {
        this.scrollDrag = -1;
        if (this.tab == 0) this.compose!.pointerUp(event.id);
        else this.instruments!.pointerUp(event.id);
        event.hit();
    }

    override pointerExit(event: PointerEvent): void {
        this.scrollDrag = -1;
        if (this.tab == 0) this.compose!.cancel(event.id);
        else this.instruments!.cancel(event.id);
    }

    // The wheel or trackpad scrolls the innermost area under the pointer.
    override pointerScroll(event: ScrollEvent): void {
        let at = this.toLocal(event.position);
        this.hitAt(at);
        let area = this.painter.areaAt(at);
        if (area == null) return;
        let delta = event.delta.y;
        if (area.horizontal && Mathf.abs(event.delta.x) > Mathf.abs(event.delta.y)) delta = event.delta.x;
        this.painter.scrollBy(area.id, -delta / this.zoom);
        event.hit();
    }

    override keyboardEvent(event: KeyboardEvent): bool {
        if (this.tab == 0 && this.compose!.keyboardEvent(event)) return true;
        // Escape silences everything, whatever is playing.
        if (event.phase == "down" && <i32>event.key == 256) {
            this.compose!.player.stop();
            this.studio.panic();
            return true;
        }
        if (this.tab == 0) return false;
        return this.instruments!.keyboardEvent(event);
    }

    override textEvent(event: TextInput): bool {
        if (this.tab == 0) return this.compose!.textEvent(event);
        return false;
    }
}
