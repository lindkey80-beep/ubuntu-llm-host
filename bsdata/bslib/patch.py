"""Official Blood Strike patch metadata and CDN asset resolver."""

from __future__ import annotations

import hashlib
import json
import os
import urllib.error
import urllib.request
from pathlib import Path

from . import payload
from .config import PATCH_ASSET_HOST, PATCH_MD5_URL, PATCH_SECTIONS, PATCHLIST_TEMPLATE
from .mpk import hash_to_path


def http_get(url: str, timeout: int = 60) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "bsdata/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as response:
        return response.read()


def parse_patch_md5(raw: bytes) -> dict:
    """Parse the small ``spike_patchmd5_*`` file.

    The first five lines are version, patchlist MD5, two numeric counters, and
    the website URL; a JSON config object follows.
    """
    text = raw.decode("utf-8-sig")
    lines = text.splitlines()
    if len(lines) < 2:
        raise ValueError("invalid patchmd5 metadata")
    version = lines[0].strip()
    patchlist_md5 = lines[1].strip()
    header = [line.strip() for line in lines[:5]]
    info = {
        "version": version,
        "patchlist_md5": patchlist_md5,
        "header": header,
        "config": {},
    }
    brace = text.find("{")
    if brace >= 0:
        try:
            info["config"] = json.loads(text[brace:])
        except json.JSONDecodeError:
            info["config"] = {}
    return info


def load_patch_info(
    metadata_dir,
    force: bool = False,
    offline: bool = False,
) -> dict:
    """Load current patch metadata from cache or the official endpoint."""
    metadata_dir = Path(metadata_dir)
    metadata_dir.mkdir(parents=True, exist_ok=True)
    cache_path = metadata_dir / "spike_patchmd5_android_astc_512_py3.txt"
    raw = None
    if cache_path.exists() and not force:
        raw = cache_path.read_bytes()
    if raw is None or force:
        if offline:
            if raw is None:
                raise RuntimeError(
                    "offline mode: missing cached patch metadata at %s" % cache_path
                )
        else:
            try:
                raw = http_get(PATCH_MD5_URL)
                tmp = cache_path.with_suffix(".part")
                tmp.write_bytes(raw)
                os.replace(tmp, cache_path)
            except Exception as exc:
                if cache_path.exists():
                    print("WARN: patch metadata download failed, using cache:", exc)
                    raw = cache_path.read_bytes()
                else:
                    raise
    info = parse_patch_md5(raw)
    info["metadata_path"] = str(cache_path)
    return info


def _verify_bytes(raw: bytes, expected_md5: str | None, label: str) -> None:
    if not expected_md5:
        return
    got = hashlib.md5(raw).hexdigest()
    if got != expected_md5:
        raise ValueError(
            "%s MD5 mismatch: expected %s, got %s" % (label, expected_md5, got)
        )


def load_patchlist(
    metadata_dir,
    version: str,
    expected_md5: str | None,
    force: bool = False,
    offline: bool = False,
) -> bytes:
    """Return raw patchlist JSON bytes, downloading and verifying if needed."""
    metadata_dir = Path(metadata_dir)
    metadata_dir.mkdir(parents=True, exist_ok=True)
    cache_path = metadata_dir / ("patchlist_%s.json" % version)
    if cache_path.exists() and not force:
        raw = cache_path.read_bytes()
        try:
            _verify_bytes(raw, expected_md5, "patchlist %s" % version)
            return raw
        except ValueError:
            if offline:
                raise
    if offline:
        raise RuntimeError(
            "offline mode: missing verified patchlist cache at %s" % cache_path
        )
    url = PATCHLIST_TEMPLATE.format(version=version)
    raw = http_get(url, timeout=120)
    _verify_bytes(raw, expected_md5, "patchlist %s" % version)
    tmp = cache_path.with_name(cache_path.name + ".part")
    tmp.write_bytes(raw)
    os.replace(tmp, cache_path)
    return raw


class PatchClient:
    """Resolve repository hashes against a patch manifest and cached CDN files."""

    def __init__(
        self,
        version: str,
        manifest: dict,
        cache_dir,
        asset_host: str = PATCH_ASSET_HOST,
    ):
        self.version = version
        self.manifest = manifest
        self.cache_dir = Path(cache_dir)
        self.asset_host = asset_host.rstrip("/")
        self.common = manifest.get("common", {}) or {}
        self.astc = manifest.get("android_astc_512", {}) or {}
        self._sections = {"common": self.common, "android_astc_512": self.astc}
        self._astc_by_base = {}
        for key in self.astc:
            self._astc_by_base.setdefault(key.rsplit(".", 1)[0], []).append(key)
        self._mem = {}
        self._common_lookup = self.common

    def resolve_hash(self, hash_bytes):
        """Return ``(section, key, [md5, size])`` for a repository hash."""
        vp = hash_to_path(hash_bytes)
        if vp in self.common:
            return "common", vp, self.common[vp]
        if vp in self.astc:
            return "android_astc_512", vp, self.astc[vp]
        for key in self._astc_by_base.get(vp, ()):
            return "android_astc_512", key, self.astc[key]
        if vp + ".4" in self.astc:
            return "android_astc_512", vp + ".4", self.astc[vp + ".4"]
        return None

    def _fetch_url(self, section: str, key: str, md5hex: str, size: int) -> bytes:
        out = self.cache_dir / section / key
        if out.exists():
            b = out.read_bytes()
            if len(b) == size and hashlib.md5(b).hexdigest() == md5hex:
                return b
        out.parent.mkdir(parents=True, exist_ok=True)
        url = "%s/%s/%s/%s" % (self.asset_host, self.version, section, key)
        b = http_get(url, timeout=60)
        if len(b) != size or hashlib.md5(b).hexdigest() != md5hex:
            raise ValueError(
                "patch asset validation failed: %s (%d/%d bytes, md5=%s)"
                % (url, len(b), size, hashlib.md5(b).hexdigest())
            )
        tmp = out.with_name(out.name + ".part.%d" % os.getpid())
        tmp.write_bytes(b)
        os.replace(tmp, out)
        return b

    def _download(self, section: str, key: str, meta):
        md5hex, size = meta
        cache_key = (section, key)
        if cache_key in self._mem:
            return self._mem[cache_key]
        try:
            b = self._fetch_url(section, key, md5hex, int(size))
        except Exception as exc:
            print("  patch fetch WARN", section, key, exc)
            return None
        decoded, _encoding = payload.decode(b)
        self._mem[cache_key] = decoded
        return decoded

    def fetch_hash(self, hash_bytes):
        """Return ``(decoded_bytes, section, [md5,size])`` or ``(None,None,None)``."""
        found = self.resolve_hash(hash_bytes)
        if not found:
            return None, None, None
        section, key, meta = found
        return self._download(section, key, meta), section, meta

    def fetch_path(self, path: str):
        """Fetch a logical path from the ``common`` patch section, if present."""
        if path in self._common_lookup:
            meta = self._common_lookup[path]
            return (
                self._download("common", path, meta),
                "common",
                meta,
            )
        return None, None, None


def load_patch_client(
    metadata_dir,
    cache_dir,
    patchlist_path=None,
    version=None,
    force_metadata: bool = False,
    offline: bool = False,
    asset_host: str = PATCH_ASSET_HOST,
):
    """Build a :class:`PatchClient` from metadata/CDN or an explicit patchlist.

    When ``patchlist_path`` is supplied, it is treated as an already downloaded
    manifest JSON. Pass ``version`` as well to avoid any metadata request.
    """
    info = None
    raw = None
    manifest_path = Path(patchlist_path) if patchlist_path else None
    if manifest_path is not None:
        raw = manifest_path.read_bytes()
        if version is None:
            info = load_patch_info(
                metadata_dir, force=force_metadata, offline=offline
            )
            version = info["version"]
        else:
            # Try to validate against cached metadata when it matches this version.
            try:
                info = load_patch_info(metadata_dir, force=False, offline=True)
            except Exception:
                info = None
            if info and info.get("version") != version:
                info = None
        if info and info.get("version") == version:
            _verify_bytes(raw, info.get("patchlist_md5"), "patchlist %s" % version)
    else:
        info = load_patch_info(
            metadata_dir, force=force_metadata, offline=offline
        )
        if version is None:
            version = info["version"]
        expected = (
            info.get("patchlist_md5") if version == info.get("version") else None
        )
        raw = load_patchlist(
            metadata_dir,
            version,
            expected,
            force=force_metadata,
            offline=offline,
        )
    manifest = json.loads(raw.decode("utf-8-sig"))
    if not isinstance(manifest, dict):
        raise ValueError("patchlist is not a JSON object")
    for section in PATCH_SECTIONS:
        if section not in manifest:
            raise ValueError("patchlist missing section: %s" % section)
    return PatchClient(
        version,
        manifest,
        cache_dir,
        asset_host=asset_host,
    )
