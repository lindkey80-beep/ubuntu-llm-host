"""Package a generated viewer directory as a zip archive."""

from __future__ import annotations

import os
import zipfile
from pathlib import Path


def package_viewer(viewer_dir, zip_path=None, log=print) -> dict:
    viewer = Path(viewer_dir)
    if not viewer.is_dir():
        raise FileNotFoundError("viewer directory not found: %s" % viewer)
    if zip_path is None:
        zip_path = viewer.with_name(viewer.name + ".zip")
    zip_path = Path(zip_path)
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    tmp = zip_path.with_name(zip_path.name + ".part.%d" % os.getpid())
    files = sorted(p for p in viewer.rglob("*") if p.is_file())
    try:
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for path in files:
                arcname = path.relative_to(viewer).as_posix()
                zf.write(path, arcname)
        os.replace(tmp, zip_path)
    finally:
        if tmp.exists():
            tmp.unlink()
    result = {
        "zip_path": str(zip_path),
        "files": len(files),
        "bytes": zip_path.stat().st_size,
    }
    log(
        "packaged %d files -> %s (%d bytes)"
        % (result["files"], result["zip_path"], result["bytes"])
    )
    return result
