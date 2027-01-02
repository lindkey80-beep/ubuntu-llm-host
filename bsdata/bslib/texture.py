"""ASTC Texture2D decoding and offline-JPEG embedding helpers."""

from __future__ import annotations

import base64
import io
import math
import struct

from . import payload


def _import_image():
    try:
        from PIL import Image
    except ImportError as exc:  # pragma: no cover - dependency hint
        raise RuntimeError(
            "Pillow is required; run: pip install pillow texture2ddecoder"
        ) from exc
    return Image


def _import_astc():
    try:
        import texture2ddecoder
    except ImportError as exc:  # pragma: no cover - dependency hint
        raise RuntimeError(
            "texture2ddecoder is required; run: pip install pillow texture2ddecoder"
        ) from exc
    return texture2ddecoder


def decode_texture_entry(entry: dict, fetch_hash, warn=None):
    """Decode a repository Texture2D entry into a PIL RGBA image.

    ``fetch_hash`` is a callable accepting the entry's 16-byte hash and
    returning decoded bytes. Returns ``None`` when the texture cannot be
    fetched or decoded.
    """
    Image = _import_image()
    texture2ddecoder = _import_astc()
    name = entry["name"]
    b = fetch_hash(entry["hash_bytes"])
    if not b or b[:4] != b"\x02\x02\x02\x01":
        if warn:
            warn(
                "texture not found/bad: %s (len=%s)"
                % (name, len(b) if b else None)
            )
        return None
    fmt = b[5]
    pos = 0x28
    mips = []
    while pos + 20 <= len(b):
        sz, w, h, d, pt, raw = struct.unpack_from("<IHHHHI", b, pos)
        tag = b[pos + 16 : pos + 20]
        if tag not in (b"NNNN", b"ZZZ4") or sz < 20 or pos + sz > len(b):
            break
        body = b[pos + 20 : pos + sz]
        try:
            decoded = (
                body
                if tag == b"NNNN"
                else payload.decode(b[pos + 16 : pos + sz])[0]
            )
        except Exception as exc:
            if warn:
                warn("mip decode failed: %s (%s)" % (name, exc))
            break
        mips.append((w, h, decoded, tag))
        pos += sz
    if not mips:
        return None
    w, h, raw, tag = mips[-1]
    if fmt == 0x2B:
        bw = bh = 8
    elif fmt == 0x26:
        bw = bh = 4
    else:
        if warn:
            warn("unknown texture format %#x for %s" % (fmt, name))
        return None
    blocks = len(raw) // 16
    grid = int(round(math.sqrt(blocks)))
    width = grid * bw
    height = grid * bh
    rgba = texture2ddecoder.decode_astc(raw, width, height, bw, bh)
    return Image.frombytes("RGBA", (width, height), rgba)


def is_base_texture(name: str) -> bool:
    lower = name.lower()
    return (
        lower.endswith("_d")
        or lower.endswith("_diff")
        or "_d_" in lower
    )


def embed_size_limit(name: str) -> int:
    return 512 if is_base_texture(name) else 256


def texture_to_data_url(image, limit: int, quality: int) -> str:
    Image = _import_image()
    im2 = image.convert("RGB")
    if max(im2.size) > limit:
        im2.thumbnail((limit, limit), Image.LANCZOS)
    buf = io.BytesIO()
    im2.save(buf, "JPEG", quality=quality, optimize=True)
    return "data:image/jpeg;base64," + base64.b64encode(buf.getvalue()).decode(
        "ascii"
    )
