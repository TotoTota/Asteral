#!/usr/bin/env python3
"""Writes a copy of a GGUF whose BF16 token embedding is Q8_0; every other tensor is copied byte for byte.

    gguf-embedding-q8.py <in.gguf> <out.gguf>

Splash keeps the token embedding in GPU memory. In DASLab's GSQ-RCO quants it is BF16 (2.69 GB for Muse Glimmer 1.5),
which alone pushes the model over the GPU budget of a 24 GB Mac; Q8_0 takes 1.43 GB. The rows are quantized as
llama.cpp's quantize_row_q8_0_ref does (blocks of 32: an f16 scale and 32 int8 codes). Needs only numpy (Splash's own
Python has it). The output is written beside its final name and renamed when complete.
"""
import os
import struct
import sys

import numpy as np

BF16, Q8_0 = 30, 8
SCALAR = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}


def q8_0(raw):
    """BF16 bytes (a multiple of 32 values) as Q8_0 blocks."""
    x = (np.frombuffer(raw, "<u2").astype("<u4") << 16).view("<f4").reshape(-1, 32)
    d = np.abs(x).max(axis=1, keepdims=True) / np.float32(127)
    inv = np.divide(np.float32(1), d, out=np.zeros_like(d), where=d != 0)
    v = x * inv
    q = np.trunc(v + np.copysign(np.float32(0.5), v)).astype(np.int8)
    out = np.empty((len(x), 34), np.uint8)
    out[:, :2] = d.astype("<f2").view(np.uint8).reshape(-1, 2)
    out[:, 2:] = q.view(np.uint8)
    return out.tobytes()


def main(src, dst):
    with open(src, "rb") as f:
        def u(fmt):
            return struct.unpack("<" + fmt, f.read(struct.calcsize("<" + fmt)))[0]

        def string():
            return f.read(u("Q"))

        def value(kind):
            if kind == 8:
                return string()
            if kind == 9:
                item, count = u("I"), u("Q")
                if item in SCALAR:
                    f.seek(SCALAR[item] * count, 1)
                else:
                    for _ in range(count):
                        value(item)
                return None
            return f.read(SCALAR[kind])

        if f.read(4) != b"GGUF" or u("I") != 3:
            sys.exit("not a GGUF v3 file")
        tensors, pairs = u("Q"), u("Q")
        align = 32
        for _ in range(pairs):
            key = string()
            v = value(u("I"))
            if key == b"general.alignment":
                align = struct.unpack("<I", v)[0]
        head_end = f.tell()
        infos = []
        for _ in range(tensors):
            name = string()
            dims = [u("Q") for _ in range(u("I"))]
            infos.append([name, dims, u("I"), u("Q")])
        pad = lambda n: -n % align
        data = f.tell() + pad(f.tell())
        end = os.path.getsize(src) - data
        order = sorted(infos, key=lambda t: t[3])
        spans = {t[0]: (t[3], n[3] if n else end) for t, n in zip(order, order[1:] + [None])}
        table = next((t for t in infos if t[0] == b"token_embd.weight"), None)
        if table is None or table[2] != BF16 or table[1][0] % 32:
            sys.exit("the token embedding is not a BF16 table")
        values = table[1][0] * table[1][1]

        offset, places = 0, {}
        for name, _, _, _ in order:
            size = values // 32 * 34 if name == table[0] else spans[name][1] - spans[name][0]
            places[name] = offset
            offset += size + pad(size)
        part = dst + ".part"
        with open(part, "wb") as o:
            f.seek(0)
            o.write(f.read(head_end))
            for name, dims, kind, _ in infos:
                o.write(struct.pack("<Q", len(name)) + name + struct.pack("<I", len(dims)))
                o.write(struct.pack(f"<{len(dims)}Q", *dims))
                o.write(struct.pack("<IQ", Q8_0 if name == table[0] else kind, places[name]))
            o.write(b"\0" * pad(o.tell()))
            base = o.tell()
            for name, _, _, _ in order:
                assert o.tell() == base + places[name]
                start, stop = spans[name]
                f.seek(data + start)
                left = values * 2 if name == table[0] else stop - start
                while left:
                    chunk = f.read(min(left, 64 << 20))
                    if not chunk:
                        sys.exit("the file ends early")
                    left -= len(chunk)
                    o.write(q8_0(chunk) if name == table[0] else chunk)
                o.write(b"\0" * pad(o.tell() - base))
        os.replace(part, dst)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
