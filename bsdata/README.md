# bsdata — Blood Strike AK-47 extraction & viewer pipeline

`bsdata/` contains the complete reproducible logic for extracting the Blood Strike
AK-47 (`gun_id 40`), its modular attachments, all 20 optics/scopes, textures, OBJ/MTL
exports, offline WebGL2 viewer data, packaging and hosting. Only Python source files
and documentation are tracked here; every generated asset is rebuilt by the code.

## Requirements

- Python 3.10+
- `pillow` (`pip install pillow`)
- `texture2ddecoder` (`pip install texture2ddecoder`)
- system `liblz4` (`liblz4.so.1`, e.g. `apt install liblz4-1`)
- source `com.netease.newspike.xapk` (not tracked here)
- `cloudflared` on PATH for public hosting (`serve`)

## Quick start

Run from the repository root:

```bash
# 1. Build the full viewer bundle from the XAPK + official patch CDN
python3 -m bsdata build --xapk com.netease.newspike.xapk --out ak47_viewer

# Optional: also create ak47_viewer.zip
python3 -m bsdata build --xapk com.netease.newspike.xapk --out ak47_viewer --package

# 2. Publish a public URL (Cloudflare Quick Tunnel)
python3 -m bsdata serve --viewer ak47_viewer

# Package an existing build
python3 -m bsdata package --viewer ak47_viewer
```

`python3 bsdata/bsdata.py ...` works as a direct-file alternative to `python3 -m bsdata ...`.

## CLI commands

| Command | Purpose |
| --- | --- |
| `extract-xapk --xapk PATH [--base-dir DIR] [--force]` | Extract `Resources.mpk`, `Resources1.mpk`, `Resources.mpkinfo` from the XAPK (`base_mpk.apk`). |
| `fetch-metadata [--metadata-dir DIR] [--version VER] [--cloud-res]` | Fetch `spike_patchmd5_android_astc_512_py3.txt` and the matching verified patchlist into the cache. |
| `build [--xapk PATH \| --base-dir DIR] [--out DIR] [--work-dir DIR] [--offline] [--package]` | Extract repository/meshes/materials/textures from base MPKs + patch CDN and generate the viewer bundle. |
| `package --viewer DIR [--zip PATH]` | Zip a generated viewer folder. |
| `serve --viewer DIR [--port N] [--no-tunnel]` | Serve the viewer publicly via Quick Tunnel (default); prints a reachable `https://*.trycloudflare.com` URL. |
| `config` | Print configured gun id, slots, defaults and optics list. |

`build` options include `--patchlist PATH --patch-version VER` (use an explicit downloaded
patchlist, e.g. offline/cached), `--metadata-dir`/`--patch-cache` overrides, `--refresh-metadata`,
`--force-extract-base` and `--offline`.

## Generated outputs

`build` writes into `--out` (default `ak47_viewer/`):

- `index.html`, `style.css`, `viewer.js`, `README.md` — standalone offline WebGL2 viewer.
- `data/parts.js`, `data/textures.js`, `data/hands.js` — geometry, embedded JPEG textures,
  and the skinned first-person hand mesh + skeleton + decoded AK-47 viewmodel animations.
- `assets/textures/*.png` — lossless ASTC-decoded textures.
- `assets/meshes/*.obj` + `*.mtl` — base, optic, and rest-pose hand mesh exports.
- `manifest.json` — metadata: slots, optics, sockets, hands skeleton/animations, patch version, texture list.

Work/cache files live in `--work-dir` (default `bsdata_work/`): `base/`, `metadata/`,
`patch_cache/`. Neither generated folder should be committed to `bsdata/`.

## First-person hands & animations

`build` also extracts the male first-person arms (`Character/Characters/Fps_arm/10051mv1_h`,
model `char_male_10037mv24_hand`), including skin weights, `.MESSIAH` SkinSkeleton inverse
bind matrices, the `Char/Animation_test_JP/base.skeleton` 116-node viewmodel rig, and
embedded ACL 1.1 animation clips (`idle_pose`, `fire`, `fire_last`, `raise`, `raise_new`,
`reload`, `reload_empty`, `inspect`, `drop`, `jog_pose`, `sprint_pose`). The viewer adds a
**Hands + Animation** mode with clip selection, play/pause, looping, seeking, orbit and
auto-orbit. All ACL decoding is pure Python (`bsdata/bslib/acl.py`).

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — pipeline stages, modules, algorithms.
- [DATA_FORMATS.md](DATA_FORMATS.md) — binary and generated data formats.
- [UPDATING.md](UPDATING.md) — update conventions and checklist.
- [CHANGELOG.md](CHANGELOG.md) — change history.

## Public testing

Do not hand out localhost URLs for testing. Use `python3 -m bsdata serve --viewer ak47_viewer`
to get a reachable public HTTPS URL, or open `index.html` directly for local/offline viewing.
