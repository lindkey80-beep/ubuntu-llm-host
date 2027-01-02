"""Decode MPK payload containers.

Supported encodings observed in Blood Strike MPK payloads:

* stored / uncompressed
* ``ZZZ4`` — uint32 little-endian uncompressed size followed by an LZ4 block
* ``CCCC`` wrapping a ``ZZZ4`` block (with a footer)
* masked zlib (``\\xe2\\x06`` magic)
"""

from __future__ import annotations

import ctypes
import ctypes.util
import struct
import zlib


def _load_lz4():
    candidates = [
        ctypes.util.find_library("lz4"),
        "liblz4.so.1",
        "liblz4.so",
    ]
    last_error = None
    for name in candidates:
        if not name:
            continue
        try:
            lib = ctypes.CDLL(name)
            lib.LZ4_decompress_safe.argtypes = [
                ctypes.c_void_p,
                ctypes.c_void_p,
                ctypes.c_int,
                ctypes.c_int,
            ]
            lib.LZ4_decompress_safe.restype = ctypes.c_int
            return lib
        except OSError as exc:  # pragma: no cover - depends on host libs
            last_error = exc
    raise RuntimeError(
        "liblz4 is required (install liblz4-1 or liblz4). Last error: %s"
        % (last_error,)
    )


_LZ4 = None


def lz4_block(data: bytes, want: int) -> bytes:
    global _LZ4
    if _LZ4 is None:
        _LZ4 = _load_lz4()
    out = ctypes.create_string_buffer(want)
    got = _LZ4.LZ4_decompress_safe(data, out, len(data), want)
    if got != want:
        raise ValueError("LZ4 returned %d bytes, expected %d" % (got, want))
    return out.raw


def decode_masked_zlib(payload: bytes) -> bytes:
    buf = bytearray(payload)
    offset = (len(buf) - 8) % 37
    masked_len = min(128 - offset, len(buf))
    for i in range(masked_len):
        buf[i] ^= 0x9A
    stream_len = len(buf) if masked_len == len(buf) else len(buf) - 8
    return zlib.decompress(bytes(buf[:stream_len]))


def decode(payload: bytes):
    """Return ``(decoded_bytes, encoding_name)``."""
    if payload[:4] == b"ZZZ4":
        want = struct.unpack_from("<I", payload, 4)[0]
        return lz4_block(payload[8:], want), "zzz4"
    if payload[:4] == b"CCCC":
        if payload[4:8] == b"ZZZ4":
            want = struct.unpack_from("<I", payload, 8)[0]
            body = payload[12:-20] if len(payload) > 20 else payload[12:]
            return lz4_block(body, want), "cccc+zzz4"
        return payload, "stored"
    if payload[:2] == b"\xe2\x06":
        return decode_masked_zlib(payload), "masked-zlib"
    return payload, "stored"
