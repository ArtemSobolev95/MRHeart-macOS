#!/usr/bin/env python3
"""Converts the weights of MONAI's ventricular_short_axis_3label bundle (MIT) into the compact file the
plugin reads: 8-bit integers with one scale per output channel.

    python3 convert_model.py model.pt ventricles.htnet
"""
import struct, sys
import numpy as np, torch

sd = torch.load(sys.argv[1], map_location="cpu", weights_only=True)
sd = sd.get("model", sd)
out = open(sys.argv[2], "wb")
out.write(b"HTNET001")

def tensor(p, kind=0, act=None):
    w, b = sd[p + ".weight"].float().numpy(), sd[p + ".bias"].float().numpy()
    if kind: w = w.transpose(1, 0, 2, 3)          # transposed convolution: (in, out, ..) -> (out, in, ..)
    cout, cin, k = w.shape[:3]
    flat = w.reshape(cout, -1)
    scale = np.maximum(np.abs(flat).max(1), 1e-12) / 127
    q = np.clip(np.rint(flat / scale[:, None]), -127, 127).astype("i1")
    out.write(struct.pack("<4if", kind, cin, cout, k, float(sd[act][0]) if act else float("nan")))
    out.write(scale.astype("<f4").tobytes()); out.write(b.astype("<f4").tobytes()); out.write(q.tobytes())

def unit(p, kind=0): tensor(p + ".conv", kind, p + ".adn.A.weight")

p = "model"
for level in range(5):
    q = p if level == 4 else p + ".0"
    unit(q + ".conv.unit0"); unit(q + ".conv.unit1"); tensor(q + ".residual")
    p += ".1.submodule"
p = p[: -len(".1.submodule")]
for level in range(3, -1, -1):
    p = p[: -len(".1.submodule")]
    unit(p + ".2.0", 1)
    if level: unit(p + ".2.1.conv.unit0")
    else: tensor(p + ".2.1.conv.unit0.conv")
out.close()
