"""
Convert a recorded WAV voice clip into a C header for the ESP32.

Usage:
    python wav2h.py hot.wav voice_hot
    python wav2h.py cold.wav voice_cold

Input: any 16-bit PCM WAV (mono or stereo, any sample rate).
Output: voice_hot.h / voice_cold.h  (22050 Hz, 16-bit, mono) -> put next to the .ino
Keep clips short (1-3 seconds). ~44 KB of flash per second.
"""
import struct
import sys
import wave

TARGET_RATE = 22050


def main():
    if len(sys.argv) != 3:
        sys.exit("Usage: python wav2h.py <input.wav> <name>   e.g. python wav2h.py hot.wav voice_hot")
    src, name = sys.argv[1], sys.argv[2]

    with wave.open(src, "rb") as w:
        ch, sw, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        if sw != 2:
            sys.exit("WAV must be 16-bit PCM (Audacity: File > Export > WAV, Signed 16-bit PCM)")
        raw = struct.unpack("<%dh" % (n * ch), w.readframes(n))

    # stereo -> mono
    mono = raw if ch == 1 else [sum(raw[i:i + ch]) // ch for i in range(0, len(raw), ch)]

    # resample to 22050 Hz (linear interpolation)
    if rate != TARGET_RATE:
        out_len = int(len(mono) * TARGET_RATE / rate)
        res = []
        for i in range(out_len):
            pos = i * rate / TARGET_RATE
            a = int(pos)
            b = min(a + 1, len(mono) - 1)
            frac = pos - a
            res.append(int(mono[a] * (1 - frac) + mono[b] * frac))
        mono = res

    # normalize to ~90% volume so it is loud on the speaker
    peak = max(1, max(abs(s) for s in mono))
    gain = min(4.0, 29000 / peak)
    mono = [max(-32768, min(32767, int(s * gain))) for s in mono]

    with open(name + ".h", "w") as f:
        f.write("#pragma once\n#include <stdint.h>\n\n")
        f.write("const uint32_t %s_len = %d;\n" % (name, len(mono)))
        f.write("const int16_t %s[] = {\n" % name)
        for i in range(0, len(mono), 16):
            f.write("  " + ", ".join(str(s) for s in mono[i:i + 16]) + ",\n")
        f.write("};\n")

    print("Wrote %s.h  (%.2f s, %d samples)" % (name, len(mono) / TARGET_RATE, len(mono)))


if __name__ == "__main__":
    main()
