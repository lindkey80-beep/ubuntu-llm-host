"""High-level rebuild pipeline: metadata, repository, extraction, viewer."""

from __future__ import annotations

import json
from pathlib import Path

from . import config
from .extract import extract_bundle
from .mpk import BaseMpkStore
from .patch import (
    PATCH_ASSET_HOST,
    PatchClient,
    http_get,
    load_patch_client,
    load_patch_info,
    load_patchlist,
)
from .repository import Repository
from .viewer_assets import write_viewer

PATCH_CLOUD_RES_URL = (
    "https://g83naxx1ena.update.easebar.com/pl/spike_cloud_res.txt"
)


def load_repository(base_store, log=print):
    """Read and parse ``resource.repository`` from the base MPK store."""
    blob, encoding, _row = base_store.fetch_path("resource.repository")
    if blob is None:
        raise RuntimeError("resource.repository not found in base MPK files")
    repo = Repository(blob)
    log(
        "repository parsed: %d entries (%s, %d bytes)"
        % (len(repo.entries), encoding, len(blob))
    )
    return repo


def refresh_metadata(metadata_dir, version=None, force=True, include_cloud_res=False,
                     log=print):
    """Fetch official patch metadata and patchlist into ``metadata_dir``."""
    metadata_dir = Path(metadata_dir)
    info = load_patch_info(metadata_dir, force=force, offline=False)
    current_version = info["version"]
    target_version = version or current_version
    expected_md5 = info.get("patchlist_md5") if target_version == current_version else None
    raw = load_patchlist(
        metadata_dir, target_version, expected_md5, force=True, offline=False
    )
    manifest = json.loads(raw.decode("utf-8-sig"))
    result = {
        "version": target_version,
        "patchlist_md5": expected_md5,
        "metadata_path": info.get("metadata_path"),
        "patchlist_path": str(metadata_dir / ("patchlist_%s.json" % target_version)),
        "sections": {
            key: len(value)
            for key, value in manifest.items()
            if isinstance(value, dict)
        },
    }
    if include_cloud_res:
        try:
            cloud_raw = http_get(PATCH_CLOUD_RES_URL, timeout=60)
            cloud_path = metadata_dir / "spike_cloud_res.txt"
            cloud_path.write_bytes(cloud_raw)
            result["cloud_res_path"] = str(cloud_path)
        except Exception as exc:
            log("WARN: cloud_res metadata fetch failed:", exc)
    log(
        "patch metadata ready: version=%s patchlist=%s"
        % (result["version"], result["patchlist_path"])
    )
    return result


def build_bundle(
    work_dir,
    out_dir,
    xapk_path=None,
    base_dir=None,
    patchlist_path=None,
    patch_version=None,
    metadata_dir=None,
    cache_dir=None,
    force_metadata=False,
    force_extract_base=False,
    offline=False,
    log=print,
):
    """Run the complete pipeline and write the viewer bundle to ``out_dir``."""
    from .xapk import extract_base_assets

    work = Path(work_dir)
    work.mkdir(parents=True, exist_ok=True)
    if base_dir is None:
        base_dir = work / "base"
        if xapk_path is None:
            default_xapk = Path("com.netease.newspike.xapk")
            if default_xapk.is_file():
                xapk_path = str(default_xapk)
        if not (Path(base_dir) / "Resources.mpkinfo").is_file() or force_extract_base:
            if xapk_path is None:
                raise RuntimeError(
                    "provide --xapk or --base-dir, or place "
                    "com.netease.newspike.xapk in the current directory"
                )
            extract_base_assets(
                xapk_path, base_dir, force=force_extract_base, log=log
            )
    else:
        base_dir = Path(base_dir)

    metadata_dir = Path(metadata_dir) if metadata_dir else work / "metadata"
    cache_dir = Path(cache_dir) if cache_dir else work / "patch_cache"

    patch_client = load_patch_client(
        metadata_dir,
        cache_dir,
        patchlist_path=patchlist_path,
        version=patch_version,
        force_metadata=force_metadata,
        offline=offline,
        asset_host=PATCH_ASSET_HOST,
    )
    resolved_version = patch_client.version

    with BaseMpkStore(base_dir) as base_store:
        repo = load_repository(base_store, log=log)
        stats = extract_bundle(
            repo,
            base_store,
            patch_client,
            out_dir,
            resolved_version,
            log=log,
        )

    write_viewer(out_dir, resolved_version, stats=stats)
    stats = dict(stats)
    stats["out_dir"] = str(Path(out_dir))
    stats["patch_version"] = resolved_version
    log(
        "viewer written to %s (parts=%d optics=%d textures=%d obj=%d)"
        % (
            out_dir,
            stats.get("base_parts", 0),
            stats.get("optics", 0),
            stats.get("textures", 0),
            stats.get("obj_files", 0),
        )
    )
    return stats
