# Architecture

## Pipeline

```
XAPK (base_mpk.apk)
  -> Resources.mpk / Resources1.mpk / Resources.mpkinfo
  -> MurmurHash3 + mpkinfo lookup -> resource.repository
  -> Repository parser (models, meshes, materials, textures)
       + official patch metadata/patchlist/CDN cache
  -> AssetFetcher (base MPK first, patch CDN fallback)
  -> Mesh decoder (.MESSIAH v8) + Material parser + ASTC Texture2D decoder
  -> base parts (16) + optics/scopes (20, painted submeshes) + optic_none
  -> first-person hands: SkinSkeleton + skinned mesh (W4B_I4B), JP base.skeleton,
     AK47 viewmodel .anim clips decoded with pure-Python ACL 1.1 decoder
  -> assets/ PNG + OBJ/MTL, data/parts.js, data/textures.js, data/hands.js, manifest.json
  -> embedded frontend (index.html, style.css, viewer.js, README.md)
  -> optional zip packaging + public Quick Tunnel serving
```

## Modules

| Module | Responsibility |
| --- | --- |
| `bsdata/cli.py` | Argument parsing and command dispatch (`extract-xapk`, `fetch-metadata`, `build`, `package`, `serve`, `config`). |
| `bsdata/bslib/config.py` | AK-47 constants: gun id, base slots/parts, defaults, 20 optics, shader filter, sockets, notes. |
| `bsdata/bslib/xapk.py` | Stream-extract base MPK files from the nested `base_mpk.apk` in the XAPK. |
| `bsdata/bslib/mpk.py` | `Resources.mpkinfo` parser, MurmurHash3 path lookup, MPK payload reader. |
| `bsdata/bslib/payload.py` | Payload decompression: stored, `ZZZ4` LZ4, `CCCC+ZZZ4`, masked zlib. |
| `bsdata/bslib/repository.py` | Messiah `.repository` index parser (types, folders, entries, related hashes). |
| `bsdata/bslib/patch.py` | Official patch metadata, verified patchlist download/cache, patch CDN resolver. |
| `bsdata/bslib/mesh.py` | `.MESSIAH` v8 mesh decoder (vertices, UVs, submeshes, normals, bbox, W4B/I4B skin stream). |
| `bsdata/bslib/acl.py` | Pure-Python ACL 1.1 compressed clip decoder (keyframes, variable tracks, quats). |
| `bsdata/bslib/motion.py` | `.skeleton` tree, `.anim` wrapper + embedded ACL clip, `.MESSIAH` SkinSkeleton parser. |
| `bsdata/bslib/material.py` | Optic material parser and base material texture-property resolver. |
| `bsdata/bslib/texture.py` | Texture2D mip/ASTC decode and offline JPEG data-URL embedding. |
| `bsdata/bslib/extract.py` | Builds base/optic geometry groups, PNGs, OBJ/MTL, viewer JS data, manifest. |
| `bsdata/bslib/viewer_assets.py` | Embedded HTML/CSS/JS frontend and generated viewer README writer. |
| `bsdata/bslib/pipeline.py` | Orchestrates base extraction, metadata/patch client, repository load, build. |
| `bsdata/bslib/package.py` | Zip packaging for the generated viewer bundle. |
| `bsdata/bslib/hosting.py` | Static HTTP server + Cloudflare Quick Tunnel public URL hosting. |

## Key behaviors

- Base parts resolve from `AR01v13`; receiver resolves from shared `Effect/Effect_com/ytwf/AKv2_H_P4v1`.
- Optics live in `Character/Weaponry/AR/AKv19`; only painted submeshes (shader prefix `9ff8a402`) are kept, skipping emissive reticle/glass overlays.
- Base-part fetch checks base MPK first, then patch CDN. Optic fetch probes MPK path suffixes (`", ".4", ".1"...`) then patch CDN.
- Patch assets are MD5 + size verified and cached under `<work>/patch_cache/<section>/<key>`.
- Viewer embeds geometry in `data/parts.js` and resized JPEG texture data URLs in `data/textures.js`, so `index.html` works offline/from `file://`.
- First-person hands are extracted from `Fps_arm/10051mv1_h`; JP skeleton animation tracks map by bone name. The viewer performs CPU linear-blend skinning from exported inverse-bind matrices and interpolates ACL keyframes (slerp for rotations).
