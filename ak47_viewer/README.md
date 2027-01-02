# Blood Strike — AK-47 (gun_id 40) Extracted Asset Viewer

Standalone, offline WebGL2 viewer for the base AK-47, its modular attachments, and all 20 AK-47 optics/scopes.

## Run

Open `index.html` directly in a modern browser for offline viewing.

For public/shared testing, publish this folder with the `bsdata` helper from the repository root (it starts a static server plus a Cloudflare Quick Tunnel and prints a public HTTPS URL):

```bash
python3 -m bsdata serve --viewer ak47_viewer
```

WebGL2 is required. For implementation details and full build instructions, see `bsdata/README.md`.

## What was extracted

- **Base AK-47** (`AR01v13`, `gun_id 40`): 16 parts — receiver, 5 barrels/handguards, 3 magazines, pistol grip, 4 stocks, rear sight, bolt carrier.
  - Receiver uses shared `Effect/Effect_com/ytwf/AKv2_H_P4v1`.
  - All modular alternatives are available in the viewer dropdowns and in `assets/meshes`.
- **Optics/scopes** (`Character/Weaponry/AR/AKv19`): 20 optics plus "None (iron sights)".
  - Includes shared optics `Sight_H_P8v40` (Barrettv2) and `Sight_H_P8v59` (AR01v12 / SVD).
  - Painted material submeshes are kept; emissive reticle/glass overlay quads are skipped.
- **Textures**: 131 lossless PNGs in `assets/textures`, decoded from ASTC.
- **Meshes**: 37 OBJ + MTL pairs in `assets/meshes` (16 base + 20 optics).
- **Offline viewer data**: `data/parts.js` and `data/textures.js` (textures embedded as JPEG data URLs).
- **Manifest**: `manifest.json` with part/optic metadata, bboxes, material/texture names, and notes.

## Why the XAPK was incomplete

The supplied XAPK only includes the base MPK payload. The high-poly AK-47 parts and most optics are streamed as patch assets and were missing from the XAPK.

They were downloaded from the official Blood Strike patch CDN:

- Patch metadata: `https://g83naxx1ena.update.easebar.com/pl/spike_patchmd5_android_astc_512_py3.txt` and `spike_cloud_res.txt`
- Current resolved patch version: `202612301205`
- Asset base: `https://g83naxx1ena.gph.easebar.com/202612301205/`
- Sections used: `common` (meshes, materials) and `android_astc_512` (textures)
- Every downloaded file was verified against the patchlist MD5 and size, then decompressed (`ZZZ4`/LZ4) and ASTC textures decoded with `texture2ddecoder`.

## Viewer controls

- Drag = orbit, wheel/pinch = zoom, double-click or **Reset view** = reset camera
- Auto-rotate / Normal map / Wireframe toggles
- Exploded view slider
- Attachment/optic dropdowns and per-slot enable checkboxes

## Notes

- Missing optic mix textures fall back to the dark material color `[78, 82, 92]`.
- Mesh coordinates are in assembled weapon space.
- Previews: `preview_base.png` and `preview_scope_p8v40.png`.
