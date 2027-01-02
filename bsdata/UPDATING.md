# Updating bsdata

Every change to extraction logic, configuration, formats or generated content must include
the matching Python/doc update and a `CHANGELOG.md` entry in the same commit on `main`.

## Checklist

1. Edit code under `bsdata/bslib/` or `bsdata/cli.py` (viewer frontend strings live in
   `bslib/viewer_assets.py`).
2. Update docs that changed (`README.md`, `ARCHITECTURE.md`, `DATA_FORMATS.md`).
3. Add a dated entry to `CHANGELOG.md`.
4. Validate:
   ```bash
   python3 -m compileall -q bsdata
   python3 -m bsdata config >/dev/null
   python3 -m bsdata build --xapk com.netease.newspike.xapk --out /tmp/ak47_viewer_check
   ```
5. Commit only `bsdata/` with a clear message, e.g.
   `bsdata: update optic material parsing and docs`.
6. Push to `origin/main`.

## Adding content

- New base modular part: add entry under `BASE_SLOTS` in `bsdata/bslib/config.py`.
- New optic: add `(model_name, label)` to `OPTICS` in `config.py`.
- Patch/CDN changes: update endpoint constants in `config.py` and `DATA_FORMATS.md` if needed.
- Never commit `bsdata_work/`, built viewer output, zips or XAPKs into `bsdata/`; only Python
  files and Markdown documentation belong here.
