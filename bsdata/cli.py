"""Command-line interface for the bsdata pipeline."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from . import __version__
from .bslib import config
from .bslib.hosting import serve_viewer
from .bslib.package import package_viewer
from .bslib.pipeline import build_bundle, refresh_metadata
from .bslib.xapk import extract_base_assets


def _summary(stats: dict) -> None:
    print(json.dumps(stats, indent=2, sort_keys=True))


def cmd_extract_xapk(args):
    result = extract_base_assets(args.xapk, args.base_dir, force=args.force)
    _summary(result)


def cmd_fetch_metadata(args):
    result = refresh_metadata(
        args.metadata_dir,
        version=args.version,
        force=True,
        include_cloud_res=args.cloud_res,
    )
    _summary(result)


def cmd_build(args):
    stats = build_bundle(
        work_dir=args.work_dir,
        out_dir=args.out,
        xapk_path=args.xapk,
        base_dir=args.base_dir,
        patchlist_path=args.patchlist,
        patch_version=args.patch_version,
        metadata_dir=args.metadata_dir,
        cache_dir=args.patch_cache,
        force_metadata=args.refresh_metadata,
        force_extract_base=args.force_extract_base,
        offline=args.offline,
    )
    if args.package:
        stats["package"] = package_viewer(args.out, args.zip)
    _summary(stats)


def cmd_package(args):
    _summary(package_viewer(args.viewer, args.zip))


def cmd_serve(args):
    serve_viewer(
        args.viewer,
        port=args.port,
        public=not args.no_tunnel,
        tunnel_bin=args.tunnel_bin,
    )


def cmd_config(_args):
    _summary(
        {
            "gun_id": config.GUN_ID,
            "weapon": config.WEAPON,
            "base_slots": [
                {
                    "id": slot_id,
                    "label": label,
                    "default": config.BASE_DEFAULTS.get(slot_id),
                    "parts": [p[0] for p in parts],
                }
                for slot_id, label, parts in config.BASE_SLOTS
            ],
            "optic_folder": config.OPTIC_FOLDER,
            "optics": [name for name, _label in config.OPTICS],
        }
    )


def build_parser():
    parser = argparse.ArgumentParser(
        prog="bsdata",
        description="Blood Strike AK-47 (gun_id 40) extraction and viewer pipeline",
    )
    parser.add_argument("--version", action="version", version=__version__)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("extract-xapk", help="extract base MPK files from an XAPK")
    p.add_argument("--xapk", required=True, help="path to XAPK or base_mpk.apk")
    p.add_argument(
        "--base-dir",
        default=str(Path("bsdata_work") / "base"),
        help="destination for Resources*.mpk* files",
    )
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_extract_xapk)

    p = sub.add_parser("fetch-metadata", help="refresh official patch metadata")
    p.add_argument(
        "--metadata-dir", default=str(Path("bsdata_work") / "metadata")
    )
    p.add_argument("--version", help="optional patch version override")
    p.add_argument("--cloud-res", action="store_true")
    p.set_defaults(func=cmd_fetch_metadata)

    p = sub.add_parser("build", help="build the complete viewer bundle")
    p.add_argument("--xapk", help="source XAPK (defaults to com.netease.newspike.xapk)")
    p.add_argument("--base-dir", help="pre-extracted directory with Resources*.mpk*")
    p.add_argument("--work-dir", default="bsdata_work")
    p.add_argument("--out", default="ak47_viewer")
    p.add_argument("--metadata-dir", help="default: <work-dir>/metadata")
    p.add_argument("--patch-cache", help="default: <work-dir>/patch_cache")
    p.add_argument("--patchlist", help="explicit patchlist JSON download")
    p.add_argument("--patch-version", help="patch version for explicit patchlist")
    p.add_argument("--refresh-metadata", action="store_true")
    p.add_argument("--force-extract-base", action="store_true")
    p.add_argument("--offline", action="store_true", help="use cached files only")
    p.add_argument("--package", action="store_true", help="also create zip")
    p.add_argument("--zip", help="explicit zip path for --package")
    p.set_defaults(func=cmd_build)

    p = sub.add_parser("package", help="zip a generated viewer folder")
    p.add_argument("--viewer", default="ak47_viewer")
    p.add_argument("--zip")
    p.set_defaults(func=cmd_package)

    p = sub.add_parser("serve", help="serve viewer publicly via Quick Tunnel")
    p.add_argument("--viewer", default="ak47_viewer")
    p.add_argument("--port", type=int, default=8000)
    p.add_argument("--no-tunnel", action="store_true", help="local debug only")
    p.add_argument("--tunnel-bin", default="cloudflared")
    p.set_defaults(func=cmd_serve)

    p = sub.add_parser("config", help="print extraction configuration")
    p.set_defaults(func=cmd_config)
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        args.func(args)
    except KeyboardInterrupt:
        return 130
    except Exception as exc:
        print("error:", exc, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
