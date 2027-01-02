# Changelog

## 2027-01-02 — 1.1.0

- Added first-person AK-47 hands/arms extraction (`Fps_arm/10051mv1_h`,
  `char_male_10037mv24_hand`): skinned mesh (`W4B_I4B`), SkinSkeleton inverse binds,
  JP viewmodel skeleton (`Char/Animation_test_JP/base.skeleton`) and 11 decoded ACL
  viewmodel animation clips (`idle_pose`, `fire`, `fire_last`, `raise`, `raise_new`,
  `reload`, `reload_empty`, `inspect`, `drop`, `jog_pose`, `sprint_pose`).
- Added pure-Python ACL 1.1 clip decoder (`bsdata/bslib/acl.py`) and Messiah
  skeleton/anim/SkinSkeleton parser (`bsdata/bslib/motion.py`).
- Viewer gains a **Hands + Animation** mode with CPU skinning, clip selection, playback,
  seeking, loop toggle, orbit and auto-orbit; build emits `data/hands.js` and hand OBJ/MTL.

## 2027-01-02 — 1.0.0

- Initial `bsdata/` release: self-contained Python pipeline for base MPK extraction,
  repository parsing, official patch metadata/CDN asset resolution, mesh/material/ASTC
  texture decoding, AK-47 base parts + 20 optics extraction, viewer bundle generation,
  zip packaging and public Quick Tunnel hosting.
- Added embedded viewer frontend writer and documentation (README, architecture, data
  formats, updating rules).
