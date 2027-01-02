"""Parser for a Messiah ``.repository`` index (decompressed bytes)."""

from __future__ import annotations

import struct


def _semicolon_list(blob: bytes, pos: int, wide: bool = False):
    n = struct.unpack_from("<I" if wide else "<H", blob, pos)[0]
    pos += 4 if wide else 2
    s = blob[pos : pos + n].decode("utf-8", "replace")
    pos += n
    return (s.split(";") if s else []), pos


def uhash_to_str(b: bytes) -> str:
    s = b.hex()
    return "%s/%s-%s-%s-%s-%s" % (
        s[:2],
        s[:8],
        s[8:12],
        s[12:16],
        s[16:20],
        s[20:],
    )


class Repository:
    """In-memory view of the game's resource repository."""

    def __init__(self, blob: bytes):
        self.blob = blob
        pos = 0
        self.version = struct.unpack_from("<I", blob, pos)[0]
        pos += 4
        pos += 2
        self.extra = struct.unpack_from("<I", blob, pos)[0]
        pos += 4
        self.types, pos = _semicolon_list(blob, pos)
        sentinel = struct.unpack_from("<H", blob, pos)[0]
        if sentinel == 0xFFFF:
            pos += 2
            self.folders, pos = _semicolon_list(blob, pos, wide=True)
        else:
            self.folders, pos = _semicolon_list(blob, pos, wide=False)
        self.entries = []
        self.by_hash = {}
        while pos + 2 + 2 + 1 + 16 + 2 <= len(blob):
            p = pos
            try:
                type_id, unk, flag = struct.unpack_from("<HHB", blob, p)
                p += 5
                h = blob[p : p + 16]
                p += 16
                nlen = struct.unpack_from("<H", blob, p)[0]
                p += 2
                if p + nlen + 6 > len(blob):
                    break
                name = blob[p : p + nlen].decode("utf-8", "replace")
                p += nlen
                folder_idx, type_idx, rel_count = struct.unpack_from("<HHH", blob, p)
                p += 6
                if p + rel_count * 16 > len(blob):
                    break
                related = [
                    blob[p + i * 16 : p + (i + 1) * 16] for i in range(rel_count)
                ]
                p += rel_count * 16
            except Exception:
                break
            folder = self.folders[folder_idx] if folder_idx < len(self.folders) else ""
            typ = self.types[type_idx] if type_idx < len(self.types) else ""
            e = {
                "type_id": type_id,
                "unk": unk,
                "flag": flag,
                "hash": uhash_to_str(h),
                "hash_bytes": h,
                "hash_hex": h.hex(),
                "name": name,
                "folder": folder,
                "type": typ,
                "related": related,
                "related_str": [uhash_to_str(r) for r in related],
            }
            self.entries.append(e)
            self.by_hash.setdefault(h, e)
            pos = p

    def path(self, e) -> str:
        leaf = e["name"].replace("\\", "_").replace(":", "_")
        if not e["folder"] or e["folder"] == "@^_^@":
            return leaf
        return "%s/%s" % (e["folder"], leaf)

    def find(self, h):
        return self.by_hash.get(h)
