"""Material parsing and texture lookup helpers."""

from __future__ import annotations

import re
import struct

UUID_RE = re.compile(
    rb"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
)


def parse_material(binary: bytes) -> dict:
    """Parse a structured material binary (used by optics).

    Returns ``{"name", "count", "subs": [{"shader", "name", "pipeline", "unk", "props"}]}``.
    """
    pos = 8
    _version = struct.unpack_from("<I", binary, pos)[0]
    pos += 4
    name_len = struct.unpack_from("<H", binary, pos)[0]
    pos += 2
    name = binary[pos : pos + name_len].decode("latin1")
    pos += name_len
    count = binary[pos]
    pos += 1
    subs = []
    for _ in range(count):
        len1 = struct.unpack_from("<H", binary, pos)[0]
        pos += 2
        s1 = binary[pos : pos + len1].decode("latin1")
        pos += len1
        len2 = struct.unpack_from("<H", binary, pos)[0]
        pos += 2
        s2 = binary[pos : pos + len2].decode("latin1")
        pos += len2
        unk = struct.unpack_from("<I", binary, pos)[0]
        pos += 4
        len3 = struct.unpack_from("<H", binary, pos)[0]
        pos += 2
        props_raw = binary[pos : pos + len3].decode("latin1")
        pos += len3
        guids = UUID_RE.findall(s1.encode())
        shader = guids[0].decode() if guids else None
        mat_name = s1[36:] if guids else s1
        props = {}
        for line in props_raw.split("\n"):
            if "=" in line:
                key, value = line.split("=", 1)
                props[key] = value
        subs.append(
            {
                "shader": shader,
                "name": mat_name,
                "pipeline": s2,
                "unk": unk,
                "props": props,
            }
        )
    return {"name": name, "count": count, "subs": subs}


def base_material_textures(repo, model: dict, mat_name: str, fetch_hash):
    """Resolve ``(base, normal, mix, label)`` for a base modular part.

    Mirrors the original text-property regex reader and related-texture naming
    fallback used for the modular AK-47 parts.
    """
    mat = None
    for rel_hash in model["related"]:
        entry = repo.by_hash.get(rel_hash)
        if entry and entry["type"] == "Material":
            mat = entry
            break
    entries = {}
    label = mat_name
    if mat:
        label = mat["name"]
        mb = fetch_hash(mat["hash_bytes"])
        if mb:
            txt = mb.decode("latin1")
            for key, slot in (
                ("tBaseMap", "d"),
                ("tNormalMap", "n"),
                ("tMixMap", "m"),
            ):
                match = re.search(key + r"=([0-9a-fA-F-]{36})", txt)
                if match:
                    try:
                        hash_bytes = bytes.fromhex(match.group(1).replace("-", ""))
                        texture = repo.by_hash.get(hash_bytes)
                        if texture and texture["type"] == "Texture2D":
                            entries[slot] = texture["name"]
                    except Exception:
                        pass
    if len(entries) < 3:
        related = []
        for rel_hash in (mat or {}).get("related", []):
            texture = repo.by_hash.get(rel_hash)
            if texture and texture["type"] == "Texture2D":
                related.append(texture["name"])
        base = mat_name.split("_mat")[0]
        for name in related:
            lower = name.lower()
            if (
                "d" not in entries
                and (lower.endswith("_d") or "_d_" in lower)
                and base.lower() in lower
            ):
                entries["d"] = name
            if (
                "n" not in entries
                and (lower.endswith("_n") or lower.endswith("_nor"))
            ):
                entries["n"] = name
            if (
                "m" not in entries
                and (
                    lower.endswith("_m")
                    or "_m1" in lower
                    or "_m2" in lower
                    or "mix" in lower
                )
            ):
                entries["m"] = name
    return entries.get("d"), entries.get("n"), entries.get("m"), label


def resolve_texture_prop(repo, value):
    """Resolve a material texture GUID property to ``(name, Texture2D entry)``."""
    if not value or value.startswith("00000000"):
        return None, None
    try:
        hash_bytes = bytes.fromhex(value.replace("-", ""))
        entry = repo.by_hash.get(hash_bytes)
        if entry and entry["type"] == "Texture2D":
            return entry["name"], entry
    except Exception:
        pass
    return None, None
