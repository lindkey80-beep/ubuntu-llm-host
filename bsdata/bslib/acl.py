"""Pure-Python decoder for Messiah's embedded ACL (Animation Compression Library) clips.

Validated against the ACL 1.1 C++ reference for Blood Strike AK-47 clips.
Rotations use positive-W quaternions; translations store xyz (the fourth
component is SSE read-ahead garbage in the reference and is ignored).
"""

from __future__ import annotations

import math
import struct

NUM_BITS = [0, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 32]


def _u16(b, o):
    return struct.unpack_from("<H", b, o)[0]


def _u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def _f32(b, o):
    return struct.unpack_from("<f", b, o)[0]


def quat_from_positive_w(x, y, z):
    w2 = 1.0 - x * x - y * y - z * z
    return (x, y, z, math.sqrt(w2) if w2 > 0.0 else 0.0)


def _bits_u(b, byte_off, bit_off, nbits):
    if nbits == 0:
        return 0
    base = byte_off + bit_off // 8
    byte_shift = bit_off % 8
    nbytes = (byte_shift + nbits + 7) // 8
    chunk = b[base : base + nbytes].ljust(nbytes, b"\0")
    v = int.from_bytes(chunk, "big")
    shift = nbytes * 8 - nbits - byte_shift
    return (v >> shift) & ((1 << nbits) - 1)


def _unpack_uxx(b, byte_off, bit_off, nbits):
    denom = float((1 << nbits) - 1)
    return tuple(
        _bits_u(b, byte_off, bit_off + k * nbits, nbits) / denom
        for k in range(3)
    )


def _unpack_vec3_96_bits(b, byte_off, bit_off):
    vals = []
    for k in range(3):
        iv = _bits_u(b, byte_off, bit_off + k * 32, 32)
        vals.append(struct.unpack(">f", iv.to_bytes(4, "big"))[0])
    return tuple(vals)


def _unpack_u48(b, off):
    return tuple(_u16(b, off + 2 * k) / 65535.0 for k in range(3))


def _unpack_u24(b, off):
    return tuple(b[off + k] / 255.0 for k in range(3))


def _mul_add(v, ext, mn):
    return tuple(v[k] * ext[k] + mn[k] for k in range(3))


def _track_state(default_words, const_words, idx):
    w = idx // 32
    mask = 1 << (31 - (idx % 32))
    d = bool(default_words[w] & mask) if w < len(default_words) else False
    c = bool(const_words[w] & mask) if w < len(const_words) else False
    return d, c


class ACLClip:
    """Decoded ACL `CompressedClip` embedded inside a `.anim` file."""

    def __init__(self, data: bytes, start: int = 0):
        self.data = data
        self.start = start
        if data[start + 8 : start + 12] != b"\x10\xac\x10\xac":
            raise ValueError("ACL clip tag not found")
        self.size = _u32(data, start)
        self.hash = _u32(data, start + 4)
        self.version = _u16(data, start + 12)
        self.clip_type = data[start + 14]
        self.hdr = h = start + 16
        self.num_bones = _u16(data, h)
        self.num_segments = _u16(data, h + 2)
        self.rot_fmt = data[h + 4]
        self.trans_fmt = data[h + 5]
        self.scale_fmt = data[h + 6]
        self.clip_rr = data[h + 7]
        self.seg_rr = data[h + 8]
        self.has_scale = bool(data[h + 9])
        self.default_scale = data[h + 10]
        self.num_samples = _u32(data, h + 12)
        self.sample_rate = _u32(data, h + 16)
        seg_hdr_off = _u16(data, h + 20)
        def_bs_off = _u16(data, h + 22)
        const_bs_off = _u16(data, h + 24)
        const_data_off = _u16(data, h + 26)
        clip_range_off = _u16(data, h + 28)
        self.num_tracks_per_bone = 3 if self.has_scale else 2
        self.num_tracks = self.num_bones * self.num_tracks_per_bone
        nb_words = (self.num_tracks + 31) // 32
        def_words = [_u32(data, h + def_bs_off + 4 * i) for i in range(nb_words)]
        const_words = [_u32(data, h + const_bs_off + 4 * i) for i in range(nb_words)]
        const_pos = h + const_data_off if const_data_off != 0xFFFF else None
        clip_pos = h + clip_range_off if clip_range_off != 0xFFFF else None

        self.segments = []
        so = h + seg_hdr_off
        for i in range(self.num_segments):
            q = so + i * 20
            self.segments.append(
                {
                    "num_samples": _u32(data, q),
                    "pose_bits": _u32(data, q + 4),
                    "fmt_off": _u32(data, q + 8),
                    "range_off": _u32(data, q + 12),
                    "track_off": _u32(data, q + 16),
                }
            )

        # Track metadata (per bone: rot, trans[, scale]).
        self.tracks = []
        for bone in range(self.num_bones):
            for ti in range(self.num_tracks_per_bone):
                idx = len(self.tracks)
                default, const = _track_state(def_words, const_words, idx)
                typ = ("rot", "trans", "scale")[ti]
                self.tracks.append(
                    {
                        "type": typ,
                        "default": default,
                        "constant": const,
                        "clip_pos": None,
                        "const_pos": None,
                        "fmt": None,
                        "range_pos": None,
                    }
                )
        coff = 0
        for tr in self.tracks:
            if not tr["default"] and tr["constant"] and const_pos is not None:
                tr["const_pos"] = const_pos + coff
                coff += 12
        cpos = 0
        for tr in self.tracks:
            if tr["default"] or tr["constant"]:
                continue
            flag = {"rot": 1, "trans": 2, "scale": 4}[tr["type"]]
            if clip_pos is not None and (self.clip_rr & flag):
                tr["clip_pos"] = clip_pos + cpos
                cpos += 24
        self.clip_range_end = cpos

        self.seg_info = []
        sample_acc = 0
        for seg in self.segments:
            fmt_pos = h + seg["fmt_off"] if seg["fmt_off"] != 0xFFFFFFFF else None
            rng_pos = h + seg["range_off"] if seg["range_off"] != 0xFFFFFFFF else None
            trk_pos = h + seg["track_off"] if seg["track_off"] != 0xFFFFFFFF else None
            foff = 0
            roff = 0
            entries = []
            for tr in self.tracks:
                typ = tr["type"]
                flag = {"rot": 1, "trans": 2, "scale": 4}[typ]
                ent = {
                    "type": typ,
                    "default": tr["default"],
                    "constant": tr["constant"],
                    "clip_pos": tr["clip_pos"],
                    "const_pos": tr["const_pos"],
                    "fmt": None,
                    "range_pos": None,
                }
                if not tr["default"] and not tr["constant"]:
                    var_fmt = (
                        self.rot_fmt == 4
                        if typ == "rot"
                        else (
                            self.trans_fmt == 3
                            if typ == "trans"
                            else self.scale_fmt == 3
                        )
                    )
                    if var_fmt:
                        ent["fmt"] = data[fmt_pos + foff]
                        foff += 1
                    if rng_pos is not None and (self.seg_rr & flag):
                        ent["range_pos"] = rng_pos + roff
                        roff += 6
                entries.append(ent)
            self.seg_info.append(
                {
                    "seg": seg,
                    "fmt_pos": fmt_pos,
                    "rng_pos": rng_pos,
                    "trk_pos": trk_pos,
                    "tracks": entries,
                    "sample_start": sample_acc,
                }
            )
            sample_acc += seg["num_samples"]
        if sample_acc != self.num_samples:
            raise ValueError("ACL sample count mismatch")

    def _segment_for_sample(self, sample):
        for info in self.seg_info:
            if info["sample_start"] <= sample < info["sample_start"] + info["seg"]["num_samples"]:
                return info
        raise IndexError("sample out of range")

    def sample(self, sample_index: int):
        """Decode one exact ACL keyframe -> list per bone {rot,trans,scale}."""
        info = self._segment_for_sample(sample_index)
        seg = info["seg"]
        local = sample_index - info["sample_start"]
        bit_off = local * seg["pose_bits"]
        trk_base = self.hdr + seg["track_off"] if seg["track_off"] != 0xFFFFFFFF else None
        data = self.data
        vals = []
        for tr in info["tracks"]:
            typ = tr["type"]
            if typ == "scale" and not self.has_scale:
                continue
            if tr["default"]:
                if typ == "rot":
                    val = (0.0, 0.0, 0.0, 1.0)
                else:
                    val = (0.0, 0.0, 0.0, 0.0)
                vals.append((typ, val))
                continue
            if tr["constant"]:
                pos = tr["const_pos"]
                if typ == "rot":
                    val = quat_from_positive_w(
                        _f32(data, pos), _f32(data, pos + 4), _f32(data, pos + 8)
                    )
                else:
                    val = (
                        _f32(data, pos),
                        _f32(data, pos + 4),
                        _f32(data, pos + 8),
                        0.0,
                    )
                vals.append((typ, val))
                continue
            rate = tr["fmt"]
            if rate is None:
                raise NotImplementedError("fixed ACL track format not implemented")
            nb = NUM_BITS[rate]
            ignore_clip = False
            ignore_seg = False
            if rate == 0:
                v = _unpack_u48(data, tr["range_pos"])
                ignore_seg = True
            elif rate == 18:
                v = _unpack_vec3_96_bits(data, trk_base, bit_off)
                ignore_clip = True
                ignore_seg = True
                bit_off += 96
            else:
                v = _unpack_uxx(data, trk_base, bit_off, nb)
                bit_off += nb * 3
            flag = {"rot": 1, "trans": 2, "scale": 4}[typ]
            rp = tr["range_pos"]
            if rp is not None and (self.seg_rr & flag) and not ignore_seg:
                v = _mul_add(v, _unpack_u24(data, rp + 3), _unpack_u24(data, rp))
            cp = tr["clip_pos"]
            if cp is not None and (self.clip_rr & flag) and not ignore_clip:
                mn = (_f32(data, cp), _f32(data, cp + 4), _f32(data, cp + 8))
                ext = (_f32(data, cp + 12), _f32(data, cp + 16), _f32(data, cp + 20))
                v = _mul_add(v, ext, mn)
            if typ == "rot":
                val = quat_from_positive_w(*v)
            else:
                val = (v[0], v[1], v[2], 0.0)
            vals.append((typ, val))
        bones = []
        idx = 0
        for _ in range(self.num_bones):
            rot = vals[idx][1]
            trans = vals[idx + 1][1]
            if self.has_scale:
                scale = vals[idx + 2][1]
                idx += 3
            else:
                scale = (1.0, 1.0, 1.0, 1.0) if self.default_scale else (0.0, 0.0, 0.0, 0.0)
                idx += 2
            bones.append({"rot": rot, "trans": trans, "scale": scale})
        return bones

    def duration(self) -> float:
        return self.num_samples / float(self.sample_rate) if self.sample_rate else 0.0
