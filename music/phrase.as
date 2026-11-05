// Phrases: arpeggio orders and a small melody notation.

import { Note } from "./pitch";

export enum Arp {
    up,
    down,
    upDown,
    downUp,
    // Lowest, highest, second lowest, second highest...
    outsideIn,
    // Alternates the lowest note with each of the others.
    pedal,
}

const ARP_NAMES: StaticArray<string> = ["up", "down", "up-down", "down-up", "outside-in", "pedal"];

export function arpName(arp: Arp): string {
    return ARP_NAMES[<i32>arp];
}

export function arpCount(): i32 {
    return ARP_NAMES.length;
}

// One cycle of the arpeggio over `notes`, which must be sorted low to high.
export function arpeggiate(notes: Array<Note>, order: Arp): Array<Note> {
    let out = new Array<Note>();
    let count = notes.length;
    if (count == 0) return out;
    if (order == Arp.up) {
        for (let i = 0; i < count; i++) out.push(notes[i]);
    } else if (order == Arp.down) {
        for (let i = count - 1; i >= 0; i--) out.push(notes[i]);
    } else if (order == Arp.upDown) {
        for (let i = 0; i < count; i++) out.push(notes[i]);
        for (let i = count - 2; i > 0; i--) out.push(notes[i]);
    } else if (order == Arp.downUp) {
        for (let i = count - 1; i >= 0; i--) out.push(notes[i]);
        for (let i = 1; i < count - 1; i++) out.push(notes[i]);
    } else if (order == Arp.outsideIn) {
        let lo = 0;
        let hi = count - 1;
        while (lo <= hi) {
            out.push(notes[lo]);
            if (hi != lo) out.push(notes[hi]);
            lo++;
            hi--;
        }
    } else {
        for (let i = 1; i < count; i++) {
            out.push(notes[0]);
            out.push(notes[i]);
        }
        if (count == 1) out.push(notes[0]);
    }
    return out;
}

// One step of a parsed melody: a note, or a rest when `note` is null.
export class MelodyStep {
    note: Note? = null;
    // Length as a multiple of the melody's step.
    length: f64 = 1;
}

// Melody notation: space separated notes, each optionally followed by
// ":<length>" in steps; "-", "." or "r" is a rest.
//   "E4 D4 C4 D4 E4 E4 E4:2 D4 D4 D4:2"
//   "C4:1.5 D4:0.5 - G4"
export function parseMelody(text: string): Array<MelodyStep> {
    let out = new Array<MelodyStep>();
    let parts = text.split(" ");
    for (let i = 0; i < parts.length; i++) {
        let part = parts[i];
        if (part.length == 0 || part == "|") continue;
        let step = new MelodyStep();
        let colon = part.indexOf(":");
        let head = part;
        if (colon >= 0) {
            head = part.substring(0, colon);
            step.length = parseFloat(part.substring(colon + 1));
            if (isNaN(step.length) || step.length <= 0) {
                throw new Error("bad length in melody step '" + part + "'");
            }
        }
        if (head != "-" && head != "." && head != "r") {
            step.note = Note.parse(head);
        }
        out.push(step);
    }
    return out;
}
