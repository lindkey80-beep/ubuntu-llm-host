"""Decoder for Messiah v8 ``.MESSIAH`` mesh payloads."""

from __future__ import annotations

import math
import struct

TOK_SIZES = {
    "P3F": 12,
    "C4B": 4,
    "N4B": 4,
    "T2F": 8,
    "T4F": 16,
    "T2H": 4,
    "T4H": 8,
    "B4H": 8,
    "W4B": 4,
    "I4B": 4,
}


def decode_mesh(b: bytes, flatten_submeshes: bool = False) -> dict:
    """Decode a v8 mesh.

    ``flatten_submeshes`` reproduces the base-part export path which
    concatenates each submesh's index slice into one index stream. Optics use
    the original index buffer and slice it per material group.
    """
    if b[:8] != b".MESSIAH":
        raise ValueError("not a .MESSIAH mesh")
    vc, icf = struct.unpack_from("<II", b, 0x14)
    pos = 0x1C
    fmts = []
    for _ in range(4):
        n = struct.unpack_from("<H", b, pos)[0]
        pos += 2
        fmts.append(b[pos : pos + n].decode("latin1"))
        pos += n
    bbox = struct.unpack_from("<10f", b, pos)
    pos += 40
    nsub = struct.unpack_from("<I", b, 0x10)[0] >> 16
    subs = []
    for _ in range(nsub):
        istart, icount, vstart, vcount = struct.unpack_from("<IIII", b, pos)
        pos += 16
        subs.append(
            {
                "istart": istart,
                "icount": icount,
                "vstart": vstart,
                "vcount": vcount,
            }
        )
    idx_start = pos
    full_idx = list(struct.unpack_from("<%dH" % icf, b, idx_start))
    vstart_data = idx_start + 2 * icf
    if not subs:
        subs = [
            {
                "istart": 0,
                "icount": icf,
                "vstart": 0,
                "vcount": vc,
            }
        ]
    if flatten_submeshes:
        idx = []
        for sm in subs:
            idx.extend(full_idx[sm["istart"] : sm["istart"] + sm["icount"]])
        if not idx:
            idx = list(full_idx)
    else:
        idx = full_idx

    off = 0
    uvo = None
    for tok in fmts[0].split("_"):
        if tok == "None":
            continue
        if tok == "T2F" and uvo is None:
            uvo = off
        off += TOK_SIZES[tok]
    stride = off
    if vstart_data + vc * stride > len(b):
        raise ValueError("mesh vertex data out of range")
    px = [0.0] * vc
    py = [0.0] * vc
    pz = [0.0] * vc
    uu = [0.0] * vc
    vv = [0.0] * vc
    for i in range(vc):
        base = vstart_data + i * stride
        x, y, z = struct.unpack_from("<3f", b, base)
        px[i] = x
        py[i] = y
        pz[i] = z
        if uvo is not None:
            u, v = struct.unpack_from("<2f", b, base + uvo)
            uu[i] = u
            vv[i] = v
    nx = [0.0] * vc
    ny = [0.0] * vc
    nz = [0.0] * vc
    for t in range(0, len(idx) - 2, 3):
        a, c, d = idx[t], idx[t + 1], idx[t + 2]
        if a >= vc or c >= vc or d >= vc:
            continue
        ax, ay, az = px[a], py[a], pz[a]
        e1x, e1y, e1z = px[c] - ax, py[c] - ay, pz[c] - az
        e2x, e2y, e2z = px[d] - ax, py[d] - ay, pz[d] - az
        fx = e1y * e2z - e1z * e2y
        fy = e1z * e2x - e1x * e2z
        fz = e1x * e2y - e1y * e2x
        # Engine winding is clockwise from outside; negate for outward normals.
        for k in (a, c, d):
            nx[k] -= fx
            ny[k] -= fy
            nz[k] -= fz
    for i in range(vc):
        length = math.sqrt(nx[i] * nx[i] + ny[i] * ny[i] + nz[i] * nz[i])
        if length > 1e-12:
            nx[i] /= length
            ny[i] /= length
            nz[i] /= length
        else:
            nx[i] = 0.0
            ny[i] = 1.0
            nz[i] = 0.0
    out = {
        "vc": vc,
        "tris": len(idx) // 3,
        "subs": subs,
        "fmts": fmts,
        "bbox": [round(x, 5) for x in bbox],
        "px": px,
        "py": py,
        "pz": pz,
        "nx": nx,
        "ny": ny,
        "nz": nz,
        "u": uu,
        "v": vv,
        "idx": idx,
    }
    # Optional per-vertex skin stream (W4B_I4B): byte weights + byte bone indices.
    stream_off = vstart_data + vc * stride
    for fmt_index in range(1, 4):
        tokens = fmts[fmt_index].split("_")
        stream_stride = sum(TOK_SIZES.get(t, 0) for t in tokens if t != "None")
        if "W4B" in tokens and "I4B" in tokens:
            if stream_off + vc * stream_stride > len(b):
                raise ValueError("mesh skin stream out of range")
            weights = []
            bones = []
            for i in range(vc):
                base = stream_off + i * stream_stride
                weights.extend(b[base : base + 4])
                bones.extend(b[base + 4 : base + 8])
            out["skin_weights"] = weights
            out["skin_bones"] = bones
            break
        stream_off += vc * stream_stride
    return out
