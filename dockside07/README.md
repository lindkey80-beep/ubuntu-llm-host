# DOCKSIDE // 07 — 1v1 Duel Arena (Godot 4.8)

A compact, original 1v1 shooter arena built for weak hardware: bright coastal-industrial CQB, orange vs teal team identity, three lanes, two overlooks, a jump-friendly container route and a central "07" pylon acting as a landmark. Players and the enemy bot are chunky low-poly soldiers (PolyMolly's *soldier*) with speed-matched 8-way directional walk / run / jog / sprint cycles, a three-phase jump, a real death clip, team-coloured uniforms and chest patches, fighting with animated first-person weapons: a pistol, an AK-47 and an AWM sniper rifle.

## Screenshots

- Player holding the AK-47 (third-person): [`DOCKSIDE07_player_ak47.png`](../DOCKSIDE07_player_ak47.png)
- First-person AK-47: [`DOCKSIDE07_ak47_first_person.png`](../DOCKSIDE07_ak47_first_person.png)

## Run it

1. Open the folder in **Godot 4.8** (GL Compatibility renderer, 1280×720).
2. Press **F5** (main scene: `scenes/main.tscn`).

Or from a terminal:

```bash
godot --path . --rendering-driver opengl3
```

Click the window to capture the mouse. Press **Esc** to release it.

## Controls

| Key | Action |
| --- | --- |
| Mouse | Look |
| `W` `A` `S` `D` | Move |
| `Shift` | Sprint (7.7 m/s vs 5.6 m/s) |
| `Space` | Jump (≈1.25 m feet height) / rise in free-cam |
| Left mouse | Fire (semi-auto pistol/sniper, full-auto AK-47) |
| Right mouse | Aim down sights / scope (Hold by default; switch Hold / Toggle in Settings) |
| `1` `2` `3` / `Q` / wheel | Select pistol / AK-47 / AWM sniper / cycle weapons |
| `G` | Reload current weapon |
| `V` | Toggle first-person ↔ third-person operator view |
| `Tab` | Detach / return free-fly inspection camera |
| `R` | Respawn at current spawn |
| `T` | Swap side (Alpha south / Bravo north) |
| `H` or `F1` | Hide / show HUD |
| In free-cam | `Space` up, `Ctrl`/`C` down, `Shift` boost |

The HUD is custom-drawn in a single `Control` (`scripts/hud.gd`, zero child nodes): team/objective plaque, compass, perf badge (FPS, draw calls, primitives), weapon/ammo/score panel, key-hint strip, reticle and live operator telemetry (position, speed, grounded state). The sniper's right-click scope uses an optical shader overlay (iris mask, machined ocular housing, barrel distortion, edge softness, radial chromatic aberration, glass vignette and breathing/recoil drift) under a full duplex/mil-dot reticle and a zoomed FOV. Aim assist is configurable in Settings: Off / Mild / Normal / Strong, Sticky + Snap / Sticky / Snap, target Auto / Body / Head, range Close / Medium / Far / Long, and an ADS-only toggle. **ADS mode** switches right-mouse aiming between **Hold** (default) and **Toggle**.

### Weapons

| Slot | Weapon | Magazine / reserve | Fire | Notes |
| --- | --- | --- | --- | --- |
| 1 | M9 | 15 / 60 | Semi, 0.19 s | Fast draw, tight hip fire; 1.3 s / 1.58 s empty reload |
| 2 | AK-47 | 30 / 90 | Auto, 0.105 s | Strong recoil climb, 52° ADS zoom; 2.25 s / 2.7 s empty reload |
| 3 | L96A1 sniper | 5 / 25 | Bolt-action, 1.15 s | 70 body / 150 head damage, 18° scope; 2.7 s / 3.07 s empty reload |

First-person weapons, gloved hands, rig/IK and every animation clip (idle, walk, sprint, ADS, fire, reload, empty reload, bolt cycle, draw) are Riposte: Frontline's real procedural models and choreography, baked into `Skeleton3D` scenes (`assets/models/riposte_vm_*.res`) and animation libraries (`assets/animations/riposte_*_anims.res`, built by `tools/build_riposte_viewmodel.gd`). The AK-47 uses the CC0 PBR model *AK* by loafbrr_1 (`assets/models/ak47_loaf_body.res` plus the separate detachable `assets/models/ak47_loaf_mag.res`, built by `tools/build_ak47_loaf.gd` from the trimmed source in `tools/source/ak47_loaf/` with embedded albedo/normal/RMAO maps) attached to the Riposte rifle bone, so the original hands and animations still drive it; the separate magazine copies follow the Riposte reload bones (seated magazine leaves the rifle, spare magazine is brought up, old magazine is dropped) and the same body + magazine are used for third-person/bot AK models. They render in a dedicated transparent `SubViewport` camera-space layer with Riposte's own FOV blend (58° → 44°), lighting, additive muzzle flash (layered star bloom, crossed forward flame plumes, sparks and warm point light) with wispy noise-billboard muzzle smoke, and the full-screen optical scope shader. Third-person players, bots and the enemy bot use the baked Riposte M9 / AK-47 / L96A1 models (`assets/models/riposte_w_*.res`); the soldier is PolyMolly's rigged *soldier* baked into `assets/models/soldier_poly.res` by `tools/build_poly_soldier.gd` (one merged 3,816-triangle skinned mesh, 25-bone skeleton, embedded palette textures, 404 KB). Its 37 baked clips cover idle, jump_start / jump_air / jump_land, death and 8-way directional walk / run / jog / sprint sets synthesised from the source cycles: playback speed is matched to ground speed, strafes and backpedals keep the torso and weapon facing forward, and `scripts/character_model.gd` handles the right-arm IK carry pose, right-hand weapon attachment, muzzle marker, team palette swap and chest patch. Gunfire and reloads use tiny synthesised WAVs.

## Mobile / touch controls

The project auto-detects phones and tablets (Android, iOS, mobile browsers, or any touchscreen as soon as the first touch arrives) and replaces the mouse + keyboard rig with an on-screen twin-thumb layout:

- **Move** — virtual joystick on the lower left; touch anywhere in the left zone and drag (analog speed, relative to where your thumb landed).
- **Look** — drag anywhere on the right side of the screen; sensitivity is tuned for thumbs (`TOUCH_LOOK_SENS` in `scripts/main.gd`).
- **JUMP** — hold to hop; holding while running climbs the crate → container route automatically.
- **SPRINT** — tap to toggle sprint on/off (button lights up amber when active).
- **VIEW** — switch between first-person and the third-person capsule view (or leave free-cam).
- **RESET** — respawn at your current spawn.

Keyboard and mouse keep working alongside touch, so the same build can be tested on a laptop. The project is locked to sensor landscape (`display/window/handheld/orientation=4`), uses `canvas_items` stretch with `expand` so the HUD and touch zones adapt to any phone aspect ratio, and draw positions are hit-tested in logical HUD space on touch events.

## The map

Playable area: **28 m × 36 m** (`x ∈ [-14, 14]`, `z ∈ [-18, 18]`), perimeter walls 6.6 m tall.

- **Spawning:** Alpha at `(0, 14.5)` facing north, Bravo at `(0, -14.5)` facing south. South half is orange, north half is teal; every piece of geometry, cover and prop is duplicated under a 180° rotation `(x, z) → (-x, -z)`, so both sides are pixel-identical in layout and cover.
- **Spawn gates:** 1.27 m hazard-coloured barriers at `z = ±11.4` with a 3.8 m central gap.
- **Centre deck & pylon:** 8.4 m × 8.4 m raised metal deck (1.0 m) with two stairs, three low cover blocks with orange/teal caps and a 6 m navy pylon carrying the 07 / duel-sector sign stack and a slowly rotating rooftop beacon. The pylon blocks the straight spawn-to-spawn sightline.
- **Shipping containers (2.5 m):** teal container on the northwest (Alpha's left, Bravo's right), orange container on the southeast — both jumpable via a 0.65 m crate → 1.5 m crate → 2.5 m roof staircase.
- **Overlooks (2.6 m):** steel platforms on the west/south side (Alpha's left flank) and the rotated east/north side, reached by 13-riser stairs. Each has a 0.9 m jump gap onto its team-coloured container roof so players can contest the high ground.
- **Bodega kiosks:** striped-awning corner kiosks in the southeast and northwest corners, with serving hatch, 24h sign, counter and roof clutter. A stacked crate sits beside each.
- **Cover & props:** three paired low concrete barriers per side, barrel clusters (solid cylinder colliders), crate stacks and planter boxes.
- **Skyline:** 13 low-poly pastel apartment blocks and palms outside the walls for depth; no gameplay collision and no extra draw calls of note (merged into the same mesh).

### Routes

- **Mid:** spawn → gate → deck stairs → pylon cover → deck edge. Fastest route, fully covered by the pylon and deck blocks.
- **Container flank:** spawn → crate/barrel pocket → 0.65 → 1.5 → 2.5 m crate climb → container roof, overlooking the deck and enemy lane.
- **Overlook flank:** spawn → outer stairs → 2.6 m platform → parapet covering the container and side lane; a running jump across the gap lands on the container roof.

## Performance

Built for integrated GPUs and low-end laptops:

| Metric | Value |
| --- | --- |
| Unique arena triangles | **9,842** (static arena; `docs/build_stats.json`) |
| Soldier (each) | **3,816 tris**, 8,690 verts, **1 merged draw surface**, 404 KB `.res` (down from the legacy Mint model's 19,280 tris) |
| Draw surfaces (static arena) | **32** (+ 11 small unmerged parts on the animated beacon / HUD) |
| Rendered primitives per frame | ≈ 66 k third-person, ≈ 77–82 k first-person (includes shadow pass, soldier model(s) and first-person viewmodel; measured in software rendering) |
| Draw calls per frame | ≈ 257 third-person, ≈ 299–302 first-person at 1280×720 with HUD (software llvmpipe) |
| Colliders | 87 box + 12 cylinder |
| Texture memory | 14 arena textures, **845 KB** total on disk (512² tiling maps, 1024² sign atlas, 512² decal atlas, 1024×512 sky) + 2 × 512×16 soldier palette textures embedded in `soldier_poly.res` |
| Renderer | `gl_compatibility`, MSAA off, screen-space AA off, 2048 px 2-split PSSM sun shadow |
| Expensive effects | SSR, SSAO, SSIL, SDFGI, glow: **all off**. No normal maps, no reflection probes, no realtime GI |

How it stays cheap:

- **Everything static is merged** into one `ArrayMesh` (`assets/meshes/arena_mesh.res`) with one surface per material (32 surfaces), with world-space triplanar-free UVs so textures tile without extra vertex data.
- **Soldier on a diet**: the PolyMolly soldier's 20 mesh parts are merged into a single 3,816-triangle skinned surface sharing one 512×16 palette atlas; 8-way locomotion is baked as clip variants so directional movement costs no extra runtime code or draw calls.
- **Small texture footprint**: all maps derive from 512 px CC0 sources, re-tinted and packed; signs and floor decals share two atlases.
- **Unshaded signs/decals**: signage is cut out of an atlas with alpha scissor, decals use alpha blend with depth-write disabled, so no extra lights or materials are created for dressing.
- **Cheap lighting recipe**: one 2-split shadowed sun, one shadowless sky fill directional light, flat colour ambient, a low-res panorama sky (64 px radiance), filmic tonemap and a very light exponential fog.
- **Minimal scripted per-frame work**: player input, one animation + IK update per active soldier, bot AI, one HUD `_draw()` and a 1-line beacon rotation.
- **HUD draws in one canvas item**: flat polygons, lines and 4 preloaded fonts.

Screenshot FPS readings (4–10) come from Mesa `llvmpipe` software rasterization in the CI environment — not representative of a real GPU.

## Verified behaviour

The capsule (`CharacterBody3D`, radius 0.38 m, height 1.80 m, `floor_max_angle` 46°, gravity 18 m/s², jump impulse 6.5 m/s) was exercised headlessly:

- straight run from Alpha spawn across the gate, up the deck stairs and into the pylon (stops at the collider);
- mirrored run from Bravo spawn (identical height profile);
- crate-to-container climb by holding forward + jump;
- walk up the overlook stairs to the 2.6 m platform;
- standing jump peak = **1.25 m** above the floor;
- running jump from the overlook parapet lands on the container roof;
- soldier model: 37 clips / 25 bones / 1 surface loaded, 8-way direction selection and speed-matched playback at player (5.6 / 7.7 m/s) and bot (2.8 / 3.8 / 4.8 m/s) speeds, jump_start → jump_air → jump_land → gait recovery, death clip + bot respawn revive, strafe-safe right-arm IK / muzzle, and ALPHA/BRAVO palette + patch swap.

## Project layout

```
project.godot               Godot 4.8 config (GL Compatibility, 1280×720)
scenes/main.tscn            Playable entry scene (arena + operator rig + HUD)
scenes/arena.tscn           Generated arena scene (mesh, colliders, lights, sky)
scripts/main.gd             Character controller, FP/TP/free-cam, input
scripts/combat.gd           3-weapon combat, bot AI, health / score
scripts/character_model.gd  PolyMolly soldier/bot model: directional speed-matched animation, jump state machine, death, team palette, chest patch, hand IK
scripts/weapon_assets.gd    Weapon stats table + Riposte 3P weapon loader/muzzle
scripts/viewmodel.gd        Riposte viewmodel (SubViewport rigs, AnimationTree, flash, scope)
scripts/hud.gd              Single-Control custom-drawn HUD
scripts/beacon.gd           Rotating rooftop beacon
tools/build_arena.gd        Procedural arena generator → arena_mesh.res + arena.tscn
tools/build_riposte_viewmodel.gd  Builds Riposte vm/tp scenes + AnimationLibraries
tools/build_ak47_loaf.gd    Builds CC0 loafbrr_1 AK body + separate magazine .res
tools/build_poly_soldier.gd Builds assets/models/soldier_poly.res from the PolyMolly soldier GLB (raw source not committed)
tools/source/ak47_loaf/     Trimmed AK OBJ + PBR PNG source for the AK builder
tools/source/poly_soldier/  Local-only PolyMolly soldier GLB for the builder (git-ignored, not redistributed)
tools/gen_assets.py         Procedural texture / sign / decal generator
assets/models/              PolyMolly soldier .res, Riposte baked weapon/viewmodel .res, AK .res, legacy GLBs, licences
assets/animations/          Baked Riposte AnimationLibraries (.res)
assets/sounds/              Tiny 22 kHz mono gun/reload WAVs (synthesised)
docs/build_stats.json       Surface / triangle / collider counts from the last bake
```

### Rebuilding

```bash
# 1. re-import assets (only needed after changing textures/fonts)
godot --headless --path . --import

# 2. regenerate assets/meshes/arena_mesh.res, scenes/arena.tscn and docs/build_stats.json
godot --headless --path . --script res://tools/build_arena.gd

# 3. optional: rebuild the AK-47 body + separate magazine meshes from tools/source/ak47_loaf/
godot --headless --path . --script res://tools/build_ak47_loaf.gd

# 4. optional: rebuild the PolyMolly soldier from the source GLB (not shipped in
#    this repo — download "soldier" from https://polymolly.dev, then either place it at
#    tools/source/poly_soldier/poly_soldier.glb or set POLY_SOLDIER_GLB=/path/to/poly_soldier.glb)
godot --headless --path . --script res://tools/build_poly_soldier.gd
```

`tools/gen_assets.py` (Python 3 + Pillow + NumPy) regenerates all textures, atlases and manifests. It reads CC0 source materials from an ambientCG cache (`$ASSET_CACHE_TEX`), a Poly Haven HDR sky (`$ASSET_CACHE_SKY`) and OFL fonts (`$ASSET_CACHE_FONTS`); the processed outputs are already committed, so running it is optional.

## Asset credits

- **Textures & signage**: generated for this project by `tools/gen_assets.py` from CC0 ambientCG materials (Concrete042A, Concrete034, CorrugatedSteel009, MetalPlates006, Planks037A, etc.) and a CC0 Poly Haven sky, plus fully original drawn signs, decals and lettering. All sources are CC0; no attribution is required.
- **Characters**: player and bot soldier: *soldier* rigged character from PolyMolly (Mercandi Media LLC), Poly Molly Free License v1.2 (https://polymolly.dev/license) — free for commercial use without attribution; no resale/redistribution of the raw files, no AI training. Baked into `assets/models/soldier_poly.res` by `tools/build_poly_soldier.gd` (merged 3,816-tri mesh with embedded palette textures, 25-bone skeleton, 37 clips; licence copy in `assets/models/LICENSE_POLYMOLLY.txt`; the raw GLB source is not redistributed). Animation clips may include motion from Quaternius' Universal Animation Library (CC0). The legacy CC0 Mint *Low-poly Soldier* from Mint's Free Animated 3D Characters (https://github.com/mintdotgg/free-animated-3d-characters; `assets/models/soldier.glb`, licence in `assets/models/LICENSE-MINT-CC0.txt`) remains in the tree unused at runtime. First-person hands/arms and third-person weapons are Riposte: Frontline baked models (below); *WRAD ARMS* CC0 1.0 licence noted in `assets/models/LICENSE-WRAD-CC0.txt`.
- **Riposte: Frontline first-person viewmodel (hands, weapons, rig/IK, reload/bolt/fire animations) and third-person weapons**: from *Riposte: Frontline Source* by BenDBSS, MIT License (Copyright (c) 2026 BenDBSS), `https://github.com/BenDBSS/Riposte-Frontline-Source`; licence copy in `assets/models/LICENSE-RIPOSTE-MIT.txt`. Baked from Riposte's procedural geometry/animation code; none of the excluded Riposte assets (name/logo, music, Mixamo soldier animations `clips.bin/json`, hit sample, non-cleared sounds) are used.
- **Gun sounds**: procedurally synthesised in-project (tiny 22 kHz mono WAVs in `assets/sounds/`, CC0).
- **Weapons**: Riposte M9 / L96A1 models (MIT, see above) baked into `assets/models/riposte_w_*.res` and `riposte_vm_*.res`. The AK-47 uses *AK* by loafbrr_1, CC0 1.0 (https://opengameart.org/content/ak), converted to `assets/models/ak47_loaf_body.res` (rifle) and `assets/models/ak47_loaf_mag.res` (separate detachable magazine) with embedded 512px albedo/normal/RMAO PBR maps by `tools/build_ak47_loaf.gd` from the trimmed source in `tools/source/ak47_loaf/`; licence in `assets/models/LICENSE_AK47_LOAF_CC0.txt`. The earlier *High-poly AK-47* by Lamoot (`assets/models/ak47_highpoly.res`, `LICENSE_AK47_HIGHPOLY_CC0.txt`) and legacy *Ultimate Guns Pack* by Quaternius, CC0 1.0 GLBs remain in `assets/models/` (unused at runtime) with `LICENSE-QUATERNIUS-CC0.txt`.
- **Fonts**: *Barlow Condensed* and *Rajdhani*, SIL Open Font License 1.1 (licences in `assets/fonts/`).
- **Engine**: Godot Engine 4.8 (MIT).
- **Design, map, code, HUD, builder**: original work for this repository; inspired by the fast, colourful CQB feel of modern mobile/PC arena shooters, without reusing any third-party assets, names or layouts.
