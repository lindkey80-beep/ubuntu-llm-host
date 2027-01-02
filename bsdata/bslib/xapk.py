"""Extract base MPK files from a Blood Strike XAPK (or base_mpk.apk)."""

from __future__ import annotations

import os
import posixpath
import shutil
import tempfile
import zipfile
from pathlib import Path

BASE_NAMES = ("Resources.mpk", "Resources1.mpk", "Resources.mpkinfo")


def _complete(out_dir: Path) -> bool:
    return all((out_dir / name).is_file() for name in BASE_NAMES)


def _copy_entry(zf: zipfile.ZipFile, info: zipfile.ZipInfo, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(dest.name + ".part.%d" % os.getpid())
    with zf.open(info, "r") as src, open(tmp, "wb") as dst:
        shutil.copyfileobj(src, dst, length=1024 * 1024)
    os.replace(tmp, dest)


def _extract_assets_zip(zf: zipfile.ZipFile, out_dir: Path, log=print) -> dict:
    extracted = {}
    for info in zf.infolist():
        if info.is_dir():
            continue
        base = posixpath.basename(info.filename)
        if base not in BASE_NAMES:
            continue
        dest = out_dir / base
        log("extract %s -> %s (%d bytes)" % (info.filename, dest, info.file_size))
        _copy_entry(zf, info, dest)
        extracted[base] = str(dest)
    missing = [name for name in BASE_NAMES if name not in extracted]
    if missing:
        raise RuntimeError(
            "base MPK files missing from archive: %s" % ", ".join(missing)
        )
    return extracted


def extract_base_assets(source: str, out_dir: str, force: bool = False, log=print) -> dict:
    """Extract Resources.mpk, Resources1.mpk and Resources.mpkinfo.

    ``source`` may be the XAPK or an extracted ``base_mpk.apk``.
    """
    source_path = Path(source)
    if not source_path.is_file():
        raise FileNotFoundError("source archive not found: %s" % source_path)
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    if _complete(out) and not force:
        log("base MPK files already present in %s (use --force to re-extract)" % out)
        return {name: str(out / name) for name in BASE_NAMES}

    with zipfile.ZipFile(source_path) as outer:
        names = outer.namelist()
        direct = [n for n in names if posixpath.basename(n) in BASE_NAMES]
        if direct:
            return _extract_assets_zip(outer, out, log=log)
        candidates = [
            n for n in names
            if n == "base_mpk.apk" or n.endswith("/base_mpk.apk")
        ]
        if not candidates:
            candidates = [n for n in names if n.endswith(".apk") and "base" in n.lower()]
        if not candidates:
            raise RuntimeError("no base_mpk.apk found in %s" % source_path)
        entry = candidates[0]
        log("extracting nested %s from %s" % (entry, source_path))
        fd, tmp_name = tempfile.mkstemp(
            prefix="bsdata_base_mpk_", suffix=".apk", dir=str(out.parent)
        )
        os.close(fd)
        tmp_path = Path(tmp_name)
        try:
            with outer.open(entry, "r") as src, open(tmp_path, "wb") as dst:
                shutil.copyfileobj(src, dst, length=1024 * 1024)
            with zipfile.ZipFile(tmp_path) as inner:
                result = _extract_assets_zip(inner, out, log=log)
        finally:
            try:
                tmp_path.unlink()
            except FileNotFoundError:
                pass
    return result
