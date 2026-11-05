// Every instrument class by index, for the compose editor to create nodes.

import { Instrument } from "../instruments/instrument";
import { ElectricPiano, GrandPiano, Organ } from "../instruments/keys";
import { CrystalBell, Glockenspiel, Kalimba, Marimba, SteelPan, TubularBells, Vibraphone } from "../instruments/mallets";
import { AcousticGuitar, FingerBass, Harp, Strings } from "../instruments/strings";
import { Brass, Flute, Lead, Pad, SynthBass } from "../instruments/synths";
import { DrumKit, DrumMachine } from "../instruments/drums";

export const INSTRUMENT_NAMES: StaticArray<string> = [
    "Grand Piano", "Electric Piano", "Organ", "Marimba", "Vibraphone", "Glockenspiel",
    "Tubular Bells", "Kalimba", "Steel Pan", "Crystal Bell", "Acoustic Guitar", "Harp",
    "Finger Bass", "Strings", "Synth Bass", "Lead", "Pad", "Brass", "Flute", "Drum Kit",
    "Drum Machine",
];

export function instrumentTypeCount(): i32 {
    return INSTRUMENT_NAMES.length;
}

export function createInstrument(type: i32): Instrument {
    if (type == 0) return new GrandPiano();
    if (type == 1) return new ElectricPiano();
    if (type == 2) return new Organ();
    if (type == 3) return new Marimba();
    if (type == 4) return new Vibraphone();
    if (type == 5) return new Glockenspiel();
    if (type == 6) return new TubularBells();
    if (type == 7) return new Kalimba();
    if (type == 8) return new SteelPan();
    if (type == 9) return new CrystalBell();
    if (type == 10) return new AcousticGuitar();
    if (type == 11) return new Harp();
    if (type == 12) return new FingerBass();
    if (type == 13) return new Strings();
    if (type == 14) return new SynthBass();
    if (type == 15) return new Lead();
    if (type == 16) return new Pad();
    if (type == 17) return new Brass();
    if (type == 18) return new Flute();
    if (type == 19) return new DrumKit();
    return new DrumMachine();
}

// The type index of an instrument by its name, or -1.
export function instrumentTypeOf(instrument: Instrument): i32 {
    for (let i = 0; i < INSTRUMENT_NAMES.length; i++) {
        if (INSTRUMENT_NAMES[i] == instrument.name) return i;
    }
    return -1;
}
