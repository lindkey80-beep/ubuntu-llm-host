"""Base MPK index (Resources.mpkinfo) and payload reader."""

from __future__ import annotations

import os
import struct
from pathlib import Path

from . import payload


def murmur3_32(data: bytes, seed: int = 0) -> int:
    data = bytes(data)
    c1 = 0xCC9E2D51
    c2 = 0x1B873593
    h = seed
    n = len(data) // 4
    for i in range(n):
        k = int.from_bytes(data[4 * i : 4 * i + 4], "little")
        k = (k * c1) & 0xFFFFFFFF
        k = ((k << 15) | (k >> 17)) & 0xFFFFFFFF
        k = (k * c2) & 0xFFFFFFFF
        h ^= k
        h = ((h << 13) | (h >> 19)) & 0xFFFFFFFF
        h = (h * 5 + 0xE6546B64) & 0xFFFFFFFF
    tail = data[4 * n :]
    k = 0
    if len(tail) >= 3:
        k ^= tail[2] << 16
    if len(tail) >= 2:
        k ^= tail[1] << 8
    if len(tail) >= 1:
        k ^= tail[0]
        k = (k * c1) & 0xFFFFFFFF
        k = ((k << 15) | (k >> 17)) & 0xFFFFFFFF
        k = (k * c2) & 0xFFFFFFFF
        h ^= k
    h ^= len(data)
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & 0xFFFFFFFF
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & 0xFFFFFFFF
    h ^= h >> 16
    return h


def hash_to_path(h) -> str:
    """Convert a 16-byte repository hash to its virtual path.

    Example: ``ab/abcdef...``. String inputs may already be hex (with optional
    dashes/slashes).
    """
    if isinstance(h, (bytes, bytearray)):
        e = bytes(h).hex()
    else:
        e = str(h).replace("-", "").replace("/", "")
    if len(e) != 32:
        raise ValueError("expected a 16-byte hash / 32 hex chars, got %r" % (h,))
    return "%s/%s-%s-%s-%s-%s" % (
        e[:2],
        e[:8],
        e[8:12],
        e[12:16],
        e[16:20],
        e[20:],
    )


class MpkInfo:
    """Parser for ``Resources.mpkinfo``.

    Layout: ``<II`` (version, count), then ``count`` records of
    ``<IIIII``: h1 signature, h2 path hash, payload offset, compressed size,
    flags. Pack index is ``flags >> 1``.
    """

    def __init__(self, path):
        self.path = Path(path)
        blob = self.path.read_bytes()
        if len(blob) < 8:
            raise ValueError("invalid mpkinfo: %s" % self.path)
        self.version, self.count = struct.unpack_from("<II", blob, 0)
        if 8 + self.count * 20 > len(blob):
            raise ValueError(
                "mpkinfo truncated: count=%d size=%d" % (self.count, len(blob))
            )
        self.rows = []
        self._by_h2 = {}
        for i in range(self.count):
            h1, h2, off, size, flags = struct.unpack_from("<IIIII", blob, 8 + i * 20)
            row = {
                "idx": i,
                "h1": h1,
                "h2": h2,
                "off": off,
                "csize": size,
                "flags": flags,
                "mpk": "Resources1.mpk" if (flags >> 1) == 1 else "Resources.mpk",
            }
            self.rows.append(row)
            self._by_h2.setdefault(h2, row)

    def entry_for(self, path: str):
        """Look up a logical path using murmur3 + h1 suffix signature."""
        raw_path = path.encode()
        h = murmur3_32(raw_path)
        row = self._by_h2.get(h)
        if not row:
            return None
        raw = row["h1"].to_bytes(4, "little")
        # h1 stores the path length (mod 256) followed by the last 3 bytes.
        if raw[0] != (len(raw_path) & 0xFF) or raw[1:] != raw_path[-3:]:
            return None
        return row


class BaseMpkStore:
    """Read logical files from base ``Resources.mpk`` / ``Resources1.mpk``."""

    def __init__(self, base_dir):
        self.base_dir = Path(base_dir)
        info_path = self.base_dir / "Resources.mpkinfo"
        if not info_path.exists():
            raise FileNotFoundError("missing %s" % info_path)
        self.info = MpkInfo(info_path)
        self._payload_cache = {}
        for name in ("Resources.mpk", "Resources1.mpk"):
            p = self.base_dir / name
            if not p.exists():
                raise FileNotFoundError("missing %s" % p)

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        self.close()
        return False

    def close(self):
        self._payload_cache.clear()

    def raw_entry(self, path: str):
        row = self.info.entry_for(path)
        if not row:
            return None, None
        pack = int(row["flags"]) >> 1
        if pack == 0:
            name = "Resources.mpk"
        elif pack == 1:
            name = "Resources1.mpk"
        else:
            return None, row
        file_path = self.base_dir / name
        off = int(row["off"])
        size = int(row["csize"])
        if off < 0 or size < 0 or off + size > os.path.getsize(file_path):
            return None, row
        with open(file_path, "rb") as f:
            f.seek(off)
            data = f.read(size)
        if len(data) != size:
            return None, row
        return data, row

    def fetch_path(self, path: str):
        """Return ``(decoded_bytes, encoding, row)`` or ``(None, None, row)``."""
        if path in self._payload_cache:
            return self._payload_cache[path]
        raw, row = self.raw_entry(path)
        if raw is None:
            result = (None, None, row)
        else:
            decoded, encoding = payload.decode(raw)
            result = (decoded, encoding, row)
        self._payload_cache[path] = result
        return result

    def fetch_hash(self, hash_bytes):
        return self.fetch_path(hash_to_path(hash_bytes))
