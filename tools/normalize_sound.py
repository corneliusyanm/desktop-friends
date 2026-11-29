#!/usr/bin/env python3
"""Makes short sound effects equally loud: trims silence, matches loudness, keeps peaks safe.

Usage: python3 -I tools/normalize_sound.py in.wav out.wav [target_dbfs]

Input: 16-bit PCM WAV, mono or stereo (convert first with
`afconvert -f WAVE -d LEI16@44100 -c 1 in.mp3 tmp.wav`). Output: 16-bit mono WAV.
Loudness is the RMS of the part that is not near silent, so a short yip and a longer woof
end up sounding about as loud. Standard library only.
"""
import array
import math
import sys
import wave


def main():
    src, dst = sys.argv[1], sys.argv[2]
    target_db = float(sys.argv[3]) if len(sys.argv) > 3 else -16.0
    with wave.open(src, "rb") as w:
        channels, width, rate = w.getnchannels(), w.getsampwidth(), w.getframerate()
        if width != 2:
            raise SystemExit(f"{src}: need 16-bit PCM")
        raw = array.array("h", w.readframes(w.getnframes()))
    if sys.byteorder == "big":
        raw.byteswap()
    # Mix to mono.
    mono = [sum(raw[i:i + channels]) / channels / 32768.0 for i in range(0, len(raw), channels)]

    peak = max(abs(s) for s in mono) or 1.0
    # Trim silence: keep from the first to the last sample above 2% of the peak, plus 20 ms.
    loud = [i for i, s in enumerate(mono) if abs(s) > peak * 0.02]
    pad = int(rate * 0.02)
    mono = mono[max(0, loud[0] - pad):min(len(mono), loud[-1] + pad)]

    # Loudness of the active part (samples above 5% of the peak).
    active = [s for s in mono if abs(s) > peak * 0.05]
    rms = math.sqrt(sum(s * s for s in active) / len(active))
    gain = 10 ** (target_db / 20) / rms
    gain = min(gain, 0.95 / peak)  # never clip
    fade = int(rate * 0.008)
    out = array.array("h")
    for i, s in enumerate(mono):
        f = min(1.0, i / fade, (len(mono) - 1 - i) / fade) if fade else 1.0
        out.append(int(max(-1.0, min(1.0, s * gain * f)) * 32767))
    if sys.byteorder == "big":
        out.byteswap()
    with wave.open(dst, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(out.tobytes())
    final_rms = 20 * math.log10(max(rms * gain, 1e-9))
    print(f"{dst}: {len(mono) / rate:.2f} s, gain {20 * math.log10(gain):+.1f} dB, "
          f"loudness {final_rms:.1f} dBFS, peak {20 * math.log10(peak * gain):.1f} dBFS")


main()
