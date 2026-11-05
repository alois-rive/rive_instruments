// The full set of preconfigured instruments, each on its own studio channel.
//
//   let band = new Band(studio);
//   band.piano.chord(chord("Fmaj7"));

import { Instrument } from "./instrument";
import { ElectricPiano, GrandPiano, Organ } from "./keys";
import { CrystalBell, Glockenspiel, Kalimba, Marimba, SteelPan, TubularBells, Vibraphone } from "./mallets";
import { AcousticGuitar, FingerBass, Harp, Strings } from "./strings";
import { Brass, Flute, Lead, Pad, SynthBass } from "./synths";
import { DrumKit, DrumMachine } from "./drums";
import { Studio } from "../studio/studio";

export class Band {
    piano: GrandPiano;
    electricPiano: ElectricPiano;
    organ: Organ;
    marimba: Marimba;
    vibraphone: Vibraphone;
    glockenspiel: Glockenspiel;
    bells: TubularBells;
    kalimba: Kalimba;
    steelPan: SteelPan;
    crystal: CrystalBell;
    guitar: AcousticGuitar;
    harp: Harp;
    bass: FingerBass;
    strings: Strings;
    synthBass: SynthBass;
    lead: Lead;
    pad: Pad;
    brass: Brass;
    flute: Flute;
    drums: DrumKit;
    machine: DrumMachine;
    all: Array<Instrument> = new Array<Instrument>();

    // Adds every instrument to the studio, with a starting mix.
    constructor(studio: Studio) {
        this.piano = studio.add(new GrandPiano());
        this.electricPiano = studio.add(new ElectricPiano());
        this.organ = studio.add(new Organ());
        this.marimba = studio.add(new Marimba());
        this.vibraphone = studio.add(new Vibraphone());
        this.glockenspiel = studio.add(new Glockenspiel());
        this.bells = studio.add(new TubularBells());
        this.kalimba = studio.add(new Kalimba());
        this.steelPan = studio.add(new SteelPan());
        this.crystal = studio.add(new CrystalBell());
        this.guitar = studio.add(new AcousticGuitar());
        this.harp = studio.add(new Harp());
        this.bass = studio.add(new FingerBass());
        this.strings = studio.add(new Strings());
        this.synthBass = studio.add(new SynthBass());
        this.lead = studio.add(new Lead());
        this.pad = studio.add(new Pad());
        this.brass = studio.add(new Brass());
        this.flute = studio.add(new Flute());
        this.drums = studio.add(new DrumKit());
        this.machine = studio.add(new DrumMachine());
        for (let i = 0; i < studio.instruments.length; i++) {
            this.all.push(studio.instruments[i]);
        }

        // A starting mix: sends, pans and inserts that suit each part.
        this.piano.mixer.reverb = 0.22;
        this.electricPiano.mixer.chorus = 0.25;
        this.electricPiano.mixer.reverb = 0.18;
        this.organ.mixer.drive = 0.15;
        this.organ.mixer.reverb = 0.12;
        this.marimba.mixer.reverb = 0.2;
        this.vibraphone.mixer.reverb = 0.28;
        this.glockenspiel.mixer.reverb = 0.3;
        this.bells.mixer.reverb = 0.35;
        this.kalimba.mixer.delay = 0.18;
        this.crystal.mixer.reverb = 0.35;
        this.crystal.mixer.delay = 0.2;
        this.guitar.mixer.reverb = 0.16;
        this.harp.mixer.reverb = 0.32;
        this.bass.mixer.reverb = 0.02;
        this.strings.mixer.chorus = 0.35;
        this.strings.mixer.reverb = 0.35;
        this.strings.mixer.width = 1.4;
        this.synthBass.mixer.drive = 0.25;
        this.synthBass.mixer.reverb = 0;
        this.lead.mixer.delay = 0.25;
        this.lead.mixer.reverb = 0.18;
        this.pad.mixer.chorus = 0.4;
        this.pad.mixer.reverb = 0.4;
        this.pad.mixer.width = 1.5;
        this.brass.mixer.reverb = 0.2;
        this.flute.mixer.reverb = 0.28;
        this.flute.mixer.delay = 0.1;
        this.drums.mixer.reverb = 0.1;
        this.machine.mixer.reverb = 0.06;
        this.machine.mixer.drive = 0.1;
    }

    named(name: string): Instrument? {
        for (let i = 0; i < this.all.length; i++) {
            if (this.all[i].name == name) return this.all[i];
        }
        return null;
    }
}
