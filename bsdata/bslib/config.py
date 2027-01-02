"""Static configuration for the Blood Strike AK-47 (gun_id 40) pipeline."""

from __future__ import annotations

GUN_ID = 40
WEAPON = "AK-47"

# Official public metadata / CDN endpoints.
PATCH_MD5_URL = (
    "https://g83naxx1ena.update.easebar.com/pl/"
    "spike_patchmd5_android_astc_512_py3.txt"
)
PATCH_ASSET_HOST = "https://g83naxx1ena.gph.easebar.com"
PATCH_CDN_HOST = "https://g83naxx1ena.gph.easebar.com"
PATCHLIST_TEMPLATE = (
    PATCH_CDN_HOST
    + "/{version}/spike_patchlist_android_astc_512_py3.txt"
)
PATCH_SECTIONS = ("common", "android_astc_512")

# Base AK-47 modular parts. Each slot is:
# (slot_id, display_label, [(part_key, model_name, folder, display_label), ...])
BASE_SLOTS = [
    (
        "receiver",
        "Receiver / Core",
        [
            (
                "AKv2_H_P4v1",
                "AKv2_H_P4v1",
                "Effect/Effect_com/ytwf",
                "Receiver P4v1 (base)",
            )
        ],
    ),
    (
        "barrel",
        "Barrel / Handguard",
        [
            (
                "AKv1_H_P2v1",
                "AKv1_H_P2v1",
                "Character/Weaponry/AR/AR01v13",
                "P2v1 (default)",
            ),
            (
                "AKv1_H_P2v2",
                "AKv1_H_P2v2",
                "Character/Weaponry/AR/AR01v13",
                "P2v2",
            ),
            (
                "AKv1_H_P2v3",
                "AKv1_H_P2v3",
                "Character/Weaponry/AR/AR01v13",
                "P2v3",
            ),
            (
                "AKv1_H_P2v5",
                "AKv1_H_P2v5",
                "Character/Weaponry/AR/AR01v13",
                "P2v5",
            ),
            (
                "AKv1_H_P2v6",
                "AKv1_H_P2v6",
                "Character/Weaponry/AR/AR01v13",
                "P2v6",
            ),
        ],
    ),
    (
        "mag",
        "Magazine",
        [
            (
                "AKv1_H_P3v1",
                "AKv1_H_P3v1",
                "Character/Weaponry/AR/AR01v13",
                "P3v1 (default)",
            ),
            (
                "AKv1_H_P3v2",
                "AKv1_H_P3v2",
                "Character/Weaponry/AR/AR01v13",
                "P3v2",
            ),
            (
                "AKv1_H_P3v5",
                "AKv1_H_P3v5",
                "Character/Weaponry/AR/AR01v13",
                "P3v5",
            ),
        ],
    ),
    (
        "grip",
        "Pistol Grip",
        [
            (
                "AKv1_H_P5v1",
                "AKv1_H_P5v1",
                "Character/Weaponry/AR/AR01v13",
                "P5v1",
            )
        ],
    ),
    (
        "stock",
        "Stock",
        [
            (
                "AKv1_H_P6v1",
                "AKv1_H_P6v1",
                "Character/Weaponry/AR/AR01v13",
                "P6v1 (default)",
            ),
            (
                "AKv1_H_P6v2",
                "AKv1_H_P6v2",
                "Character/Weaponry/AR/AR01v13",
                "P6v2",
            ),
            (
                "AKv1_H_P6v3",
                "AKv1_H_P6v3",
                "Character/Weaponry/AR/AR01v13",
                "P6v3",
            ),
            (
                "AKv1_H_P6v4",
                "AKv1_H_P6v4",
                "Character/Weaponry/AR/AR01v13",
                "P6v4",
            ),
        ],
    ),
    (
        "sight",
        "Rear Sight / Optic",
        [
            (
                "AKv1_H_P8v1",
                "AKv1_H_P8v1",
                "Character/Weaponry/AR/AR01v13",
                "P8v1",
            )
        ],
    ),
    (
        "bolt",
        "Bolt Carrier",
        [
            (
                "AKv1_H_P9v1",
                "AKv1_H_P9v1",
                "Character/Weaponry/AR/AR01v13",
                "P9v1",
            )
        ],
    ),
]

BASE_DEFAULTS = {
    "receiver": "AKv2_H_P4v1",
    "barrel": "AKv1_H_P2v1",
    "mag": "AKv1_H_P3v1",
    "grip": "AKv1_H_P5v1",
    "stock": "AKv1_H_P6v1",
    "sight": "AKv1_H_P8v1",
    "bolt": "AKv1_H_P9v1",
}

# Optics live in Character/Weaponry/AR/AKv19. The labels are user-facing.
OPTIC_FOLDER = "Character/Weaponry/AR/AKv19"
OPTICS = [
    ("Sight_H_P8v1", "P8v1 · Compact red dot"),
    ("Sight_H_P8v7", "P8v7 · Compact red dot"),
    ("Sight_H_P8v16", "P8v16 · Compact reflex"),
    ("Sight_H_P8v17", "P8v17 · Reflex sight"),
    ("Sight_H_P8v18", "P8v18 · Micro red dot"),
    ("Sight_H_P8v19", "P8v19 · Reflex sight"),
    ("Sight_H_P8v20", "P8v20 · Holographic sight"),
    ("Sight_H_P8v21", "P8v21 · Compact red dot"),
    ("Sight_H_P8v22", "P8v22 · Reflex sight"),
    ("Sight_H_P8v23", "P8v23 · Micro red dot"),
    ("Sight_H_P8v31", "P8v31 · Raised red dot"),
    ("Sight_H_P8v32", "P8v32 · Raised red dot"),
    ("Sight_H_P8v33", "P8v33 · Raised reflex"),
    ("Sight_H_P8v34", "P8v34 · 2x scope"),
    ("Sight_H_P8v35", "P8v35 · 2x scope"),
    ("Sight_H_P8v39", "P8v39 · Large scope"),
    ("Sight_H_P8v40", "P8v40 · Long-range scope (shared: Barrettv2)"),
    ("Sight_H_P8v55", "P8v55 · Scope"),
    ("Sight_H_P8v59", "P8v59 · Optic lens (shared: AR01v12 / SVD)"),
    ("Sight_H_P8v65", "P8v65 · Offset scope"),
]

# Only the painted material shader is kept for optics. Emissive reticle/glass
# overlay submeshes use a different shader GUID and are skipped.
PAINTED_SHADER_PREFIX = "9ff8a402"

SOCKETS = [
    "HP_gun",
    "HP_barrel_attach",
    "HP_acog",
    "HP_trigger",
    "HP_stock_attach",
    "HP_mag_attach",
    "HP_Hand_Left_IK",
    "HP_bullet_loose",
    "HP_pistolgrip_attach",
    "HP_brass",
    "HP_cosmetic",
    "HP_bolt",
    "HP_tip",
    "HP_laser_attach",
    "HP_grip_attach",
    "HP_sight_f",
    "HP_sight",
    "HP_flash",
    "HP_laser_attach_fx",
]

SKELETON = "Char/Weapon/AK47/base.skeleton (weapon bolt) + Char/Animation_test_JP/base.skeleton (FPS arms)"

# First-person hands/arms paired with the AK-47 viewmodel rig. The JP skeleton
# shares the Bip001 arm and 10037mv29 hand bone hierarchy.
HANDS_MODEL_NAME = "char_male_10037mv24_hand"
HANDS_FOLDER = "Character/Characters/Fps_arm/10051mv1_h"
HANDS_SKELETON_PATH = "Char/Animation_test_JP/base.skeleton"
HANDS_ANIM_PREFIX = "Char/Animation_test_JP/ani/"
HANDS_ANIM_NAMES = [
    "AK47_1_idle_pose",
    "AK47_1_fire",
    "AK47_1_fire_last",
    "AK47_1_raise",
    "AK47_1_raise_new",
    "AK47_1_reload",
    "AK47_1_reload_empty",
    "AK47_1_inspect",
    "AK47_1_drop",
    "AK47_1_jog_pose",
    "AK47_1_sprint_pose",
]
HANDS_ANIMATIONS = [
    (name, HANDS_ANIM_PREFIX + name + ".anim") for name in HANDS_ANIM_NAMES
]
RECEIVER_NOTE = (
    "Base receiver resolved from shared Effect/Effect_com/ytwf/AKv2_H_P4v1 "
    "(same AKv1 P4 receiver family). Mesh coords are in assembled weapon space."
)
TEXTURE_FALLBACK_RGB = (78, 82, 92)

MANIFEST_NOTES = [
    "Base AK-47 parts extracted from AR01v13 plus shared Effect/Effect_com/ytwf receiver.",
    "All 20 AK-47 optics/scopes retrieved from official patch CDN; painted material submeshes only.",
    "Emissive reticle/glass overlay submeshes are intentionally omitted.",
    "Missing optic mix textures fall back to the viewer dark material color [78, 82, 92].",
    "First-person hands extracted from Fps_arm/10051mv1_h (char_male_10037mv24_hand) with the full 116-node JP viewmodel skeleton and 38-bone skin weights.",
    "AK47 viewmodel hand animations decoded from embedded ACL 1.1 clips (exact 60/120 Hz keyframes) via pure-Python decoder.",
    "OBJ + lossless PNG assets are in assets/meshes and assets/textures; textures.js embeds JPEG previews for offline viewing.",
]
