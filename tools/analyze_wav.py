#!/usr/bin/env python3
"""Inspect a float WAV written by `rive . --render-audio`.

    tools/analyze_wav.py build/out.wav            level timeline + pitch
    tools/analyze_wav.py build/out.wav --window 0.05
    tools/analyze_wav.py build/check.wav --slots 21 --slot 2
                                                  one line per slot; exits 1
                                                  when a slot is silent

Prints peak and RMS per window, and the dominant pitch of each window found
by autocorrelation, so a test can check a note's timing, loudness and tuning
without listening. Pure Python: no numpy needed.
"""
import math
import struct
import sys


def read_wav(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[0:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise SystemExit("not a WAV file")
    pos = 12
    fmt = None
    samples = None
    while pos + 8 <= len(data):
        chunk, size = struct.unpack("<4sI", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + size]
        if chunk == b"fmt ":
            tag, channels, rate, _, _, bits = struct.unpack("<HHIIHH", body[:16])
            fmt = (tag, channels, rate, bits)
        elif chunk == b"data":
            samples = body
        pos += 8 + size + (size & 1)
    tag, channels, rate, bits = fmt
    if tag == 3 and bits == 32:
        values = struct.unpack("<%df" % (len(samples) // 4), samples)
    elif tag == 0xFFFE and bits == 32:
        values = struct.unpack("<%df" % (len(samples) // 4), samples)
    elif tag == 1 and bits == 16:
        values = [v / 32768 for v in struct.unpack("<%dh" % (len(samples) // 2), samples)]
    else:
        raise SystemExit("unsupported format %r" % (fmt,))
    frames = len(values) // channels
    mono = [sum(values[i * channels:(i + 1) * channels]) / channels for i in range(frames)]
    left = values[0::channels]
    right = values[1::channels] if channels > 1 else left
    return rate, mono, left, right


def pitch(window, rate, low=40.0, high=2000.0):
    n = len(window)
    if n < 64:
        return 0.0
    energy = sum(v * v for v in window)
    if energy < 1e-6:
        return 0.0
    min_lag = max(2, int(rate / high))
    max_lag = min(int(rate / low), n // 2)
    corr = {}
    for lag in range(min_lag - 1, max_lag + 1):
        corr[lag] = sum(window[i] * window[i + lag] for i in range(0, n - lag))
    best_lag = max(range(min_lag, max_lag), key=lambda lag: corr[lag])
    best = corr[best_lag]
    if best <= 0:
        return 0.0
    # A strong peak at a whole fraction of the lag is the true period.
    for k in (4, 3, 2):
        lag = int(round(best_lag / k))
        if lag >= min_lag:
            local = max(range(max(min_lag, lag - 2), min(max_lag, lag + 3)), key=lambda l: corr[l])
            if corr[local] > best * 0.85:
                best_lag = local
                break
    # Parabolic interpolation around the peak.
    a, b, c = corr[best_lag - 1], corr[best_lag], corr.get(best_lag + 1, corr[best_lag])
    denom = a - 2 * b + c
    shift = max(-0.5, min(0.5, 0.5 * (a - c) / denom)) if denom != 0 else 0
    return rate / (best_lag + shift)


def note_name(hz):
    if hz <= 0:
        return "-"
    midi = 69 + 12 * math.log2(hz / 440)
    names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    m = int(round(midi))
    cents = (midi - m) * 100
    return "%s%d%+.0fc" % (names[m % 12], m // 12 - 1, cents)


def slots(path, count, seconds):
    rate, mono, _, _ = read_wav(path)
    silent = 0
    for i in range(count):
        start = int(i * seconds * rate)
        w = mono[start:start + int(rate * min(1.0, seconds))]
        rms = math.sqrt(sum(v * v for v in w) / len(w)) if w else 0
        hz = pitch(w[:4096], rate) if rms > 0.003 else 0.0
        ok = rms > 0.004
        silent += 0 if ok else 1
        print("slot %2d  %6.2fs  rms %.3f  %-9s %s" % (i, i * seconds, rms, note_name(hz), "ok" if ok else "SILENT"))
    return silent


def main():
    path = sys.argv[1]
    if "--slots" in sys.argv:
        count = int(sys.argv[sys.argv.index("--slots") + 1])
        seconds = float(sys.argv[sys.argv.index("--slot") + 1]) if "--slot" in sys.argv else 2.0
        sys.exit(1 if slots(path, count, seconds) else 0)
    window_s = 0.1
    if "--window" in sys.argv:
        window_s = float(sys.argv[sys.argv.index("--window") + 1])
    rate, mono, left, right = read_wav(path)
    total = len(mono) / rate
    peak = max((abs(v) for v in mono), default=0)
    print("%s: %.2fs at %d Hz, peak %.3f" % (path, total, rate, peak))
    size = int(rate * window_s)
    for start in range(0, len(mono), size):
        w = mono[start:start + size]
        if not w:
            break
        wp = max(abs(v) for v in w)
        rms = math.sqrt(sum(v * v for v in w) / len(w))
        lw = left[start:start + size]
        rw = right[start:start + size]
        lr = math.sqrt(sum(v * v for v in lw) / len(lw))
        rr = math.sqrt(sum(v * v for v in rw) / len(rw))
        hz = pitch(w[:min(len(w), 4096)], rate) if rms > 0.003 else 0.0
        bar = "#" * min(40, int(rms * 200))
        print("%6.2fs peak %.3f rms %.3f L/R %.3f/%.3f %7.1f Hz %-9s %s" % (
            start / rate, wp, rms, lr, rr, hz, note_name(hz), bar))


if __name__ == "__main__":
    main()
