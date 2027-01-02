"""Messiah skeleton, animation wrapper, and SkinSkeleton parsers."""

from __future__ import annotations

import struct

from .acl import ACLClip


def _varint(b: bytes, pos: int):
    value = 0
    shift = 0
    while True:
        x = b[pos]
        pos += 1
        value |= (x & 0x7F) << shift
        if not (x & 0x80):
            return value, pos
        shift += 7


def parse_skeleton(data: bytes) -> dict:
    """Parse a Messiah `.skeleton` tree into ordered nodes.

    Node transforms are 3x4 row-vector matrices stored as 12 floats
    (rows 0..2 rotation, row 3 translation).
    """
    if len(data) < 24:
        raise ValueError("skeleton too small")
    pos = 12
    key_count = data[12]
    pos = 13
    keys = []
    for _ in range(key_count):
        end = data.index(b"\0", pos)
        keys.append(data[pos:end].decode("latin1"))
        pos = end + 1
    data_off = struct.unpack_from("<I", data, pos + 1)[0]
    pos += 9
    data_start = 12 + data_off
    total, pos = _varint(data, pos)
    schema = []
    for _ in range(total):
        k, pos = _varint(data, pos)
        c, pos = _varint(data, pos)
        schema.append((k, c))
    children = [None] * total
    next_child = 1
    for i, (_k, c) in enumerate(schema):
        children[i] = list(range(next_child, next_child + c))
        next_child += c
    toks = []
    q = data_start
    for _ in range(total):
        t = data[q + 1]
        q += 2
        if t == 1:
            end = data.index(b"\0", q)
            v = data[q:end].decode("latin1")
            q = end + 1
        elif t == 2:
            v = struct.unpack_from("<I", data, q)[0]
            q += 4
        elif t == 3:
            v = data[q]
            q += 1
        elif t == 5:
            v = struct.unpack_from("<f", data, q)[0]
            q += 4
        elif t == 6:
            v = struct.unpack_from("<d", data, q)[0]
            q += 8
        else:
            raise ValueError("unknown skeleton token type %d" % t)
        toks.append((t, v))

    def child_keyed(node, key):
        for c in children[node]:
            if keys[schema[c][0]] == key:
                return c
        return None

    nodes = []
    index = {}

    def walk(entry, parent, kind):
        ident = None
        transform = None
        for c in children[entry]:
            key = keys[schema[c][0]]
            if key == "identifier":
                ident = toks[c][1]
            elif key == "transform":
                rows = []
                for r in ("row0", "row1", "row2", "row3"):
                    rc = child_keyed(c, r)
                    rows.extend(float(x) for x in toks[rc][1].split())
                transform = rows
        if ident is not None:
            idx = len(nodes)
            nodes.append(
                {
                    "name": ident,
                    "parent": parent,
                    "kind": kind,
                    "transform": transform or [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0],
                }
            )
            if ident not in index:
                index[ident] = idx
            parent = idx
        for c in children[entry]:
            key = keys[schema[c][0]]
            if key in ("node", "socket"):
                walk(c, parent, key)

    for c in children[0]:
        if keys[schema[c][0]] == "node":
            walk(c, -1, "node")
    for i, node in enumerate(nodes):
        node["id"] = i
    return {"nodes": nodes, "index": index}


def find_acl_clip(data: bytes):
    marker = b"\x10\xac\x10\xac"
    tag = data.find(marker, 40)
    if tag < 8:
        raise ValueError("ACL clip marker not found")
    return ACLClip(data, tag - 8)


def parse_anim(data: bytes) -> dict:
    """Parse an `.anim` container and its embedded ACL clip."""
    if len(data) < 60:
        raise ValueError("anim too small")
    duration_ms = struct.unpack_from("<I", data, 32)[0]
    count = struct.unpack_from("<H", data, 48)[0]
    pos = 50
    tracks = []
    for _ in range(count):
        n = data[pos]
        name = data[pos + 1 : pos + 1 + n].decode("latin1")
        pos += 1 + n
        track_id = struct.unpack_from("<H", data, pos)[0]
        pos += 2
        tracks.append({"name": name, "id": track_id})
    clip = find_acl_clip(data)
    return {
        "duration_ms": duration_ms,
        "tracks": tracks,
        "clip": clip,
        "clip_offset": clip.start,
    }


def parse_skin_skeleton(data: bytes) -> dict:
    """Parse `.MESSIAH` SkinSkeleton payload (inverse bind matrices + names)."""
    if data[:8] != b".MESSIAH":
        raise ValueError("not a skin skeleton")
    count = struct.unpack_from("<H", data, 18)[0]
    pos = 20
    bones = []
    for _ in range(count):
        n = data[pos]
        pos += 1
        inv_bind = list(struct.unpack_from("<12f", data, pos))
        pos += 48
        name = data[pos : pos + n].decode("latin1")
        pos += n
        bones.append({"name": name, "inverse_bind": inv_bind})
    return {"bones": bones}
