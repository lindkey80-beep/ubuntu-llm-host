"""Extract the AK-47 parts, optics, textures, and viewer data."""

from __future__ import annotations

import array
import base64
import io
import json
import os
import shutil
import sys
from pathlib import Path

from . import config
from .material import (
    base_material_textures,
    parse_material,
    resolve_texture_prop,
)
from .mesh import decode_mesh
from .motion import parse_anim, parse_skeleton, parse_skin_skeleton
from .mpk import hash_to_path
from .texture import (
    decode_texture_entry,
    embed_size_limit,
    texture_to_data_url,
)


class RepositoryIndex:
    """Fast lookup helpers over a parsed Repository."""

    def __init__(self, repo):
        self.repo = repo
        self.by_type_folder_name = {}
        self.by_type_name = {}
        for entry in repo.entries:
            self.by_type_folder_name.setdefault(
                (entry["type"], entry["folder"], entry["name"]), []
            ).append(entry)
            self.by_type_name.setdefault(
                (entry["type"], entry["name"]), []
            ).append(entry)

    def find_model(self, folder, name):
        values = self.by_type_folder_name.get(("Model", folder, name), [])
        return values[0] if values else None

    def find_texture(self, name):
        values = self.by_type_name.get(("Texture2D", name), [])
        return values[0] if values else None


class AssetFetcher:
    """Fetch decoded assets from base MPKs first, then the patch CDN."""

    def __init__(self, base_store, patch_client, log=print):
        self.base_store = base_store
        self.patch_client = patch_client
        self.log = log
        self._cache = {}

    def fetch(self, hash_bytes, mode="base"):
        key = (bytes(hash_bytes), mode)
        if key in self._cache:
            return self._cache[key]
        data = None
        if self.base_store is not None:
            try:
                if mode == "optics":
                    for suffix in ("", ".4", ".1", ".2", ".3", ".5"):
                        d, _enc, _row = self.base_store.fetch_path(
                            hash_to_path(hash_bytes) + suffix
                        )
                        if d is not None:
                            data = d
                            break
                else:
                    d, _enc, _row = self.base_store.fetch_hash(hash_bytes)
                    if d is not None:
                        data = d
            except Exception as exc:
                self.log("  base MPK fetch WARN:", exc)
        if data is None and self.patch_client is not None:
            try:
                data, _section, _meta = self.patch_client.fetch_hash(hash_bytes)
            except Exception as exc:
                self.log("  patch fetch WARN:", exc)
                data = None
        self._cache[key] = data
        return data


class TextureManager:
    """Decode, store as PNG, and embed textures for the viewer."""

    def __init__(self, index, fetcher, tex_dir, log=print):
        self.index = index
        self.fetcher = fetcher
        self.tex_dir = Path(tex_dir)
        self.log = log
        self.images = {}
        self.png_written = set()
        self.tex_urls = {}

    def get_image(self, name, entry, mode):
        if name in self.images:
            return self.images[name]
        if entry is None:
            self.log("  texture entry missing:", name)
            self.images[name] = None
            return None
        image = decode_texture_entry(
            entry,
            lambda h: self.fetcher.fetch(h, mode),
            warn=self.log,
        )
        self.images[name] = image
        return image

    def save_png(self, name, image=None):
        if not name or name in self.png_written:
            return
        image = image or self.images.get(name)
        if image is None:
            return
        self.tex_dir.mkdir(parents=True, exist_ok=True)
        path = self.tex_dir / (name + ".png")
        if not path.exists():
            image.save(path)
        self.png_written.add(name)

    def embed_base(self, name, image):
        if name in self.tex_urls:
            return
        self.tex_urls[name] = texture_to_data_url(
            image, embed_size_limit(name), 90
        )

    def decode_and_embed_optics(self, name, entry):
        if not name or name in self.tex_urls:
            return
        image = self.get_image(name, entry, "optics")
        if image is None:
            return
        self.save_png(name, image)
        self.tex_urls[name] = texture_to_data_url(
            image, embed_size_limit(name), 88
        )


def _write_base_obj_mtl(mesh_dir, mesh_name, model_name, material_label, mesh,
                        base_tex, normal_tex):
    obj_path = mesh_dir / (mesh_name + ".obj")
    with open(obj_path, "w") as f:
        f.write(
            "# %s  models/%s  material=%s\n"
            % (mesh_name, model_name, material_label)
        )
        f.write("mtllib %s.mtl\n" % mesh_name)
        f.write("o %s\n" % mesh_name)
        for i in range(mesh["vc"]):
            f.write(
                "v %.6f %.6f %.6f\n"
                % (mesh["px"][i], mesh["py"][i], mesh["pz"][i])
            )
        for i in range(mesh["vc"]):
            f.write("vt %.6f %.6f\n" % (mesh["u"][i], 1.0 - mesh["v"][i]))
        for i in range(mesh["vc"]):
            f.write(
                "vn %.6f %.6f %.6f\n"
                % (mesh["nx"][i], mesh["ny"][i], mesh["nz"][i])
            )
        f.write("usemtl %s\n" % material_label)
        f.write("s 1\n")
        idx = mesh["idx"]
        for t in range(0, len(idx), 3):
            a, c, d = idx[t] + 1, idx[t + 1] + 1, idx[t + 2] + 1
            f.write(
                "f %d/%d/%d %d/%d/%d %d/%d/%d\n"
                % (a, a, a, c, c, c, d, d, d)
            )
    with open(mesh_dir / (mesh_name + ".mtl"), "w") as f:
        f.write("newmtl %s\nKd 1 1 1\n" % material_label)
        if base_tex:
            f.write("map_Kd ../textures/%s.png\n" % base_tex)
        if normal_tex:
            f.write("map_Bump ../textures/%s.png\n" % normal_tex)


def _write_optic_obj_mtl(mesh_dir, mesh_name, model_name, label, mesh, groups):
    obj_path = mesh_dir / (mesh_name + ".obj")
    with open(obj_path, "w") as f:
        f.write(
            "# %s  model=%s  folder=%s  label=%s\n"
            % (mesh_name, model_name, config.OPTIC_FOLDER, label)
        )
        f.write("mtllib %s.mtl\no %s\n" % (mesh_name, mesh_name))
        for i in range(mesh["vc"]):
            f.write(
                "v %.6f %.6f %.6f\n"
                % (mesh["px"][i], mesh["py"][i], mesh["pz"][i])
            )
        for i in range(mesh["vc"]):
            f.write("vt %.6f %.6f\n" % (mesh["u"][i], 1.0 - mesh["v"][i]))
        for i in range(mesh["vc"]):
            f.write(
                "vn %.6f %.6f %.6f\n"
                % (mesh["nx"][i], mesh["ny"][i], mesh["nz"][i])
            )
        for gi, group in enumerate(groups):
            mat_name = "%s_%d" % (mesh_name, gi)
            f.write("usemtl %s\ns 1\n" % mat_name)
            ix = group["idx"]
            for t in range(0, len(ix) - 2, 3):
                a, c, d = ix[t] + 1, ix[t + 1] + 1, ix[t + 2] + 1
                f.write(
                    "f %d/%d/%d %d/%d/%d %d/%d/%d\n"
                    % (a, a, a, c, c, c, d, d, d)
                )
    with open(mesh_dir / (mesh_name + ".mtl"), "w") as f:
        for gi, group in enumerate(groups):
            f.write("newmtl %s_%d\nKd 1 1 1\n" % (mesh_name, gi))
            textures = group.get("textures") or {}
            if textures.get("base"):
                f.write("map_Kd ../textures/%s.png\n" % textures["base"])
            if textures.get("normal"):
                f.write(
                    "map_Bump ../textures/%s.png\n" % textures["normal"]
                )


def _float32_b64(values):
    arr = array.array("f", values)
    if sys.byteorder == "big":
        arr.byteswap()
    return base64.b64encode(arr.tobytes()).decode("ascii")


def _extract_hands(index, repo, fetcher, textures, mesh_dir, log=print):
    """Extract the first-person hand mesh, rig, and AK47 viewmodel clips."""
    model_name = config.HANDS_MODEL_NAME
    folder = config.HANDS_FOLDER
    model = index.find_model(folder, model_name)
    if not model:
        log("HANDS: model missing", model_name)
        return None
    rels = [repo.by_hash[h] for h in model["related"] if h in repo.by_hash]
    mesh_e = next((e for e in rels if e["type"] == "Mesh"), None)
    skin_e = next((e for e in rels if e["type"] == "SkinSkeleton"), None)
    mat_e = next((e for e in rels if e["type"] == "Material"), None)
    if not mesh_e or not skin_e:
        log("HANDS: mesh or skin missing")
        return None
    mesh_bytes = fetcher.fetch(mesh_e["hash_bytes"], "base")
    skin_bytes = fetcher.fetch(skin_e["hash_bytes"], "base")
    if not mesh_bytes or not skin_bytes:
        log("HANDS: mesh/skin bytes missing")
        return None
    mesh = decode_mesh(mesh_bytes, flatten_submeshes=True)
    if "skin_weights" not in mesh:
        log("HANDS: mesh has no W4B_I4B skin stream")
        return None
    skin = parse_skin_skeleton(skin_bytes)
    d_tex, n_tex, m_tex, material_label = base_material_textures(
        repo, model, mat_e["name"] if mat_e else "",
        lambda h: fetcher.fetch(h, "base"),
    )
    for texture_name in (d_tex, n_tex):
        if not texture_name:
            continue
        entry = index.find_texture(texture_name)
        if entry:
            image = textures.get_image(texture_name, entry, "base")
            if image is not None:
                textures.save_png(texture_name, image)
                textures.embed_base(texture_name, image)
    if len(mesh["idx"]) > 65535:
        log("HANDS: index overflow")

    # Export rest-pose OBJ/MTL as well.
    hand_obj = "hand_" + model_name
    obj_path = mesh_dir / (hand_obj + ".obj")
    with open(obj_path, "w") as f:
        f.write("# %s  model=%s  folder=%s\n" % (hand_obj, model_name, folder))
        f.write("mtllib %s.mtl\no %s\n" % (hand_obj, hand_obj))
        for i in range(mesh["vc"]):
            f.write("v %.6f %.6f %.6f\n" % (mesh["px"][i], mesh["py"][i], mesh["pz"][i]))
        for i in range(mesh["vc"]):
            f.write("vt %.6f %.6f\n" % (mesh["u"][i], 1.0 - mesh["v"][i]))
        for i in range(mesh["vc"]):
            f.write("vn %.6f %.6f %.6f\n" % (mesh["nx"][i], mesh["ny"][i], mesh["nz"][i]))
        f.write("usemtl %s\ns 1\n" % material_label)
        ix = mesh["idx"]
        for t in range(0, len(ix) - 2, 3):
            a, c, d = ix[t] + 1, ix[t + 1] + 1, ix[t + 2] + 1
            f.write("f %d/%d/%d %d/%d/%d %d/%d/%d\n" % (a, a, a, c, c, c, d, d, d))
    with open(mesh_dir / (hand_obj + ".mtl"), "w") as f:
        f.write("newmtl %s\nKd 1 1 1\n" % material_label)
        if d_tex:
            f.write("map_Kd ../textures/%s.png\n" % d_tex)
        if n_tex:
            f.write("map_Bump ../textures/%s.png\n" % n_tex)

    # Skeleton + AK47 viewmodel animations (official patch common paths).
    skeleton_data = None
    if fetcher.patch_client is not None:
        skeleton_data, _, _ = fetcher.patch_client.fetch_path(
            config.HANDS_SKELETON_PATH
        )
    if not skeleton_data:
        log("HANDS: skeleton missing:", config.HANDS_SKELETON_PATH)
        return None
    skel = parse_skeleton(skeleton_data)
    nodes = skel["nodes"]
    index_by_name = skel["index"]
    anims = {}
    for clip_name, logical in config.HANDS_ANIMATIONS:
        raw = None
        if fetcher.patch_client is not None:
            raw, _, _ = fetcher.patch_client.fetch_path(logical)
        if not raw:
            log("  hand anim missing:", clip_name)
            continue
        parsed = parse_anim(raw)
        clip = parsed["clip"]
        tracks = []
        kept = []
        for tr in parsed["tracks"]:
            ni = index_by_name.get(tr["name"])
            if ni is not None:
                kept.append((tr["name"], ni))
                tracks.append(ni)
        values = []
        for s in range(clip.num_samples):
            pose = clip.sample(s)
            pose_by_name = {}
            # clip bone order follows track table order
            for bi, tr in enumerate(parsed["tracks"]):
                if bi >= len(pose):
                    break
                pose_by_name[tr["name"]] = pose[bi]
            for name, _ni in kept:
                p = pose_by_name.get(name)
                if p is None:
                    values.extend((0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0))
                else:
                    rx, ry, rz, rw = p["rot"]
                    tx, ty, tz = p["trans"][:3]
                    values.extend((rx, ry, rz, rw, tx, ty, tz))
        anims[clip_name] = {
            "label": clip_name.replace("AK47_1_", "").replace("_", " "),
            "fps": clip.sample_rate,
            "frames": clip.num_samples,
            "duration": parsed["duration_ms"] / 1000.0,
            "tracks": tracks,
            "data": _float32_b64(values),
        }
        log(
            "  hand anim %-20s bones=%d frames=%d fps=%d"
            % (clip_name, len(tracks), clip.num_samples, clip.sample_rate)
        )

    vbo = []
    for i in range(mesh["vc"]):
        vbo.extend(
            (
                round(mesh["px"][i], 5),
                round(mesh["py"][i], 5),
                round(mesh["pz"][i], 5),
                round(mesh["nx"][i], 3),
                round(mesh["ny"][i], 3),
                round(mesh["nz"][i], 3),
                round(mesh["u"][i], 4),
                round(mesh["v"][i], 4),
            )
        )
    hands = {
        "model": model_name,
        "folder": folder,
        "mesh": mesh_e["name"],
        "skin": skin_e["name"],
        "material": material_label,
        "tris": mesh["tris"],
        "verts": mesh["vc"],
        "bbox": mesh["bbox"],
        "formats": mesh["fmts"],
        "textures": {"base": d_tex, "normal": n_tex, "mix": m_tex},
        "bones": skin["bones"],
        "skeleton": {
            "names": [n["name"] for n in nodes],
            "parents": [n["parent"] for n in nodes],
            "rest": [round(x, 6) for n in nodes for x in n["transform"]],
            "sockets": [
                n["name"] for n in nodes
                if n["kind"] == "socket" or n["name"].startswith(("HP_", "tag_"))
            ],
        },
        "vbo": vbo,
        "idx": list(mesh["idx"]),
        "skin_weights": mesh["skin_weights"],
        "skin_bones": mesh["skin_bones"],
        "animations": anims,
        "default_animation": "AK47_1_idle_pose" if "AK47_1_idle_pose" in anims else next(iter(anims), ""),
    }
    log(
        "HANDS %s vc=%d tris=%d bones=%d anims=%d tex=%s/%s"
        % (model_name, mesh["vc"], mesh["tris"], len(skin["bones"]), len(anims), d_tex, n_tex)
    )
    return hands


def extract_bundle(repo, base_store, patch_client, out_dir, patch_version,
                   log=print):
    """Build assets, viewer data, and manifest inside ``out_dir``."""
    out = Path(out_dir)
    assets_dir = out / "assets"
    tex_dir = assets_dir / "textures"
    mesh_dir = assets_dir / "meshes"
    data_dir = out / "data"
    for directory in (tex_dir, mesh_dir, data_dir):
        if directory.exists():
            shutil.rmtree(directory)
        directory.mkdir(parents=True, exist_ok=True)

    index = RepositoryIndex(repo)
    fetcher = AssetFetcher(base_store, patch_client, log=log)
    textures = TextureManager(index, fetcher, tex_dir, log=log)

    config_slots = []
    parts_json = {}
    manifest_slots = []

    # ---------------- base modular parts ----------------
    for slot_id, slot_label, plist in config.BASE_SLOTS:
        slot_parts = []
        for part_key, model_name, folder, part_label in plist:
            log("PART", part_key)
            model = index.find_model(folder, model_name)
            if not model:
                log("  MISSING model")
                continue
            mesh_e = None
            mat_name = None
            for rel_hash in model["related"]:
                entry = repo.by_hash.get(rel_hash)
                if not entry:
                    continue
                if entry["type"] in ("Mesh", "LodMesh") and mesh_e is None:
                    mesh_e = entry
                elif entry["type"] == "Material" and mat_name is None:
                    mat_name = entry["name"]
            if not mesh_e:
                log("  MISSING mesh")
                continue
            mesh_bytes = fetcher.fetch(mesh_e["hash_bytes"], "base")
            if not mesh_bytes:
                log("  MISSING mesh bytes")
                continue
            try:
                mesh = decode_mesh(mesh_bytes, flatten_submeshes=True)
            except Exception as exc:
                log("  MESH ERR:", exc)
                continue
            d_tex, n_tex, m_tex, material_label = base_material_textures(
                repo,
                model,
                mat_name or "",
                lambda h: fetcher.fetch(h, "base"),
            )
            log(
                "  mesh %-26s vc=%d tris=%d mats=%s / %s / %s"
                % (mesh_e["name"], mesh["vc"], mesh["tris"], d_tex, n_tex, m_tex)
            )
            for texture_name in (d_tex, n_tex, m_tex):
                if texture_name and texture_name not in textures.images:
                    entry = index.find_texture(texture_name)
                    if entry:
                        textures.get_image(texture_name, entry, "base")
            for texture_name in (d_tex, n_tex, m_tex):
                if texture_name and textures.images.get(texture_name) is not None:
                    textures.save_png(texture_name, textures.images[texture_name])

            _write_base_obj_mtl(
                mesh_dir,
                mesh_e["name"],
                model_name,
                material_label,
                mesh,
                d_tex,
                n_tex,
            )

            vbo = []
            for i in range(mesh["vc"]):
                vbo.extend(
                    (
                        round(mesh["px"][i], 5),
                        round(mesh["py"][i], 5),
                        round(mesh["pz"][i], 5),
                        round(mesh["nx"][i], 3),
                        round(mesh["ny"][i], 3),
                        round(mesh["nz"][i], 3),
                        round(mesh["u"][i], 4),
                        round(mesh["v"][i], 4),
                    )
                )
            part_data = {
                "mesh": mesh_e["name"],
                "model": model_name,
                "label": part_label,
                "material": material_label,
                "tris": mesh["tris"],
                "verts": mesh["vc"],
                "bbox": mesh["bbox"],
                "fmt": mesh["fmts"][0],
                "textures": {
                    "base": d_tex,
                    "normal": n_tex,
                    "mix": m_tex,
                },
                "vbo": vbo,
                "idx": list(mesh["idx"]),
            }
            parts_json[part_key] = part_data
            slot_parts.append(
                {
                    "key": part_key,
                    "label": part_label,
                    "model": model_name,
                    "mesh": mesh_e["name"],
                    "material": material_label,
                    "tris": mesh["tris"],
                    "verts": mesh["vc"],
                    "bbox": mesh["bbox"],
                    "textures": {
                        "base": d_tex,
                        "normal": n_tex,
                        "mix": m_tex,
                    },
                }
            )
            manifest_slots.append(
                {
                    "slot": slot_id,
                    "part": part_key,
                    "model": model_name,
                    "folder": folder,
                    "mesh": mesh_e["name"],
                    "material": material_label,
                    "vertices": mesh["vc"],
                    "triangles": mesh["tris"],
                    "bbox": mesh["bbox"],
                    "formats": mesh["fmts"],
                    "textures": {
                        "base": d_tex,
                        "normal": n_tex,
                        "mix": m_tex,
                    },
                }
            )
        config_slots.append(
            {
                "id": slot_id,
                "label": slot_label,
                "default": config.BASE_DEFAULTS.get(slot_id),
                "parts": slot_parts,
            }
        )

    # Embed the base texture set at JPEG quality 90 (same order as discovery).
    for texture_name, image in textures.images.items():
        if image is not None:
            textures.embed_base(texture_name, image)

    # ---------------- optics / scopes ----------------
    opt_parts = [
        {
            "key": "optic_none",
            "label": "None (iron sights)",
            "model": None,
            "mesh": None,
            "material": None,
            "tris": 0,
            "verts": 0,
            "bbox": [0] * 10,
            "textures": {},
        }
    ]
    parts_json["optic_none"] = {
        "mesh": None,
        "model": None,
        "label": "None (iron sights)",
        "material": None,
        "tris": 0,
        "verts": 0,
        "bbox": [0] * 10,
        "fmt": "",
        "textures": {},
        "vbo": [],
        "idx": [],
    }
    manifest_optics = [
        {
            "key": "optic_none",
            "label": "None (iron sights)",
            "model": None,
            "tris": 0,
        }
    ]

    for model_name, label in config.OPTICS:
        model = index.find_model(config.OPTIC_FOLDER, model_name)
        if not model:
            log("MISSING OPTIC", model_name)
            continue
        mesh_e = next(
            (
                repo.by_hash[rel_hash]
                for rel_hash in model["related"]
                if rel_hash in repo.by_hash
                and repo.by_hash[rel_hash]["type"] in ("Mesh", "LodMesh")
            ),
            None,
        )
        mat = next(
            (
                repo.by_hash[rel_hash]
                for rel_hash in model["related"]
                if rel_hash in repo.by_hash
                and repo.by_hash[rel_hash]["type"] == "Material"
            ),
            None,
        )
        if not mesh_e or not mat:
            log("NOMESHMAT", model_name)
            continue
        mesh_bytes = fetcher.fetch(mesh_e["hash_bytes"], "optics")
        mat_bytes = fetcher.fetch(mat["hash_bytes"], "optics")
        if not mesh_bytes or not mat_bytes:
            log("NOBYTES", model_name)
            continue
        mesh = decode_mesh(mesh_bytes, flatten_submeshes=False)
        parsed_mat = parse_material(mat_bytes)
        key = "opt_" + model_name.replace("Sight_H_", "").lower()
        groups = []
        summary = {}
        tri_count = 0
        for i, submesh in enumerate(mesh["subs"]):
            if i >= len(parsed_mat["subs"]):
                break
            material_sub = parsed_mat["subs"][i]
            shader = material_sub.get("shader") or ""
            if not shader.startswith(config.PAINTED_SHADER_PREFIX):
                continue  # emissive reticle / glass overlay
            props = material_sub["props"]
            group_textures = {}
            for prop, role in (
                ("tBaseMap", "base"),
                ("tNormalMap", "normal"),
                ("tMixMap", "mix"),
            ):
                texture_name, texture_entry = resolve_texture_prop(
                    repo, props.get(prop)
                )
                group_textures[role] = texture_name
                if texture_name:
                    textures.decode_and_embed_optics(
                        texture_name, texture_entry
                    )
            idx = list(
                mesh["idx"][
                    submesh["istart"] : submesh["istart"] + submesh["icount"]
                ]
            )
            if not idx:
                continue
            groups.append(
                {
                    "idx": idx,
                    "textures": group_textures,
                    "label": material_sub.get("name") or mat["name"],
                }
            )
            tri_count += len(idx) // 3
            if not summary:
                summary = group_textures
            elif not summary.get("base") and group_textures.get("base"):
                summary = group_textures
        if not groups:
            log("NOGROUPS", model_name)
            continue
        vbo = []
        for i in range(mesh["vc"]):
            vbo.extend(
                (
                    round(mesh["px"][i], 5),
                    round(mesh["py"][i], 5),
                    round(mesh["pz"][i], 5),
                    round(mesh["nx"][i], 3),
                    round(mesh["ny"][i], 3),
                    round(mesh["nz"][i], 3),
                    round(mesh["u"][i], 4),
                    round(mesh["v"][i], 4),
                )
            )
        bbox = mesh["bbox"]
        parts_json[key] = {
            "mesh": mesh_e["name"],
            "model": model_name,
            "label": label,
            "material": mat["name"],
            "tris": tri_count,
            "verts": mesh["vc"],
            "bbox": bbox,
            "fmt": mesh["fmts"][0],
            "textures": summary,
            "vbo": vbo,
            "groups": groups,
        }
        opt_parts.append(
            {
                "key": key,
                "label": label,
                "model": model_name,
                "mesh": mesh_e["name"],
                "material": mat["name"],
                "tris": tri_count,
                "verts": mesh["vc"],
                "bbox": bbox,
                "textures": summary,
            }
        )
        manifest_optics.append(
            {
                "key": key,
                "label": label,
                "model": model_name,
                "mesh": mesh_e["name"],
                "folder": config.OPTIC_FOLDER,
                "material": mat["name"],
                "vertices": mesh["vc"],
                "triangles": tri_count,
                "bbox": bbox,
                "textures": summary,
                "groups": len(groups),
            }
        )
        _write_optic_obj_mtl(
            mesh_dir,
            mesh_e["name"],
            model_name,
            label,
            mesh,
            groups,
        )
        log(
            "OPTIC %-16s groups=%d tris=%d tex=%s"
            % (model_name, len(groups), tri_count, summary)
        )

    config_slots = [
        slot for slot in config_slots if slot["id"] != "optic"
    ] + [
        {
            "id": "optic",
            "label": "Optic / Scope",
            "default": "optic_none",
            "parts": opt_parts,
        }
    ]
    config_obj = {"slots": config_slots}

    hands = _extract_hands(index, repo, fetcher, textures, mesh_dir, log=log)
    with open(data_dir / "hands.js", "w") as f:
        f.write("window.AK_HANDS = ")
        json.dump(hands, f, separators=(",", ":"))
        f.write(";\n")

    with open(data_dir / "textures.js", "w") as f:
        f.write("window.AK_TEXTURES = ")
        json.dump(textures.tex_urls, f, separators=(",", ":"))
        f.write(";\n")
    with open(data_dir / "parts.js", "w") as f:
        f.write("window.AK_CONFIG = ")
        json.dump(config_obj, f, separators=(",", ":"))
        f.write(";\nwindow.AK_PARTS = ")
        json.dump(parts_json, f, separators=(",", ":"))
        f.write(";\n")

    patch_sections = [
        section
        for section in config.PATCH_SECTIONS
        if patch_client is None or section in patch_client.manifest
    ]
    manifest = {
        "gun_id": config.GUN_ID,
        "weapon": config.WEAPON,
        "source": (
            "Blood Strike base MPK + official current patch CDN "
            "(patch version %s; android_astc_512 textures, common "
            "meshes/materials)" % patch_version
        ),
        "slots": manifest_slots,
        "sockets": config.SOCKETS,
        "skeleton": config.SKELETON,
        "textures": sorted(textures.tex_urls.keys()),
        "note": config.RECEIVER_NOTE,
        "patch_version": patch_version,
        "patch_sections": patch_sections,
        "texture_count": len(textures.tex_urls),
        "optics": manifest_optics,
        "hands": (
            {
                "model": hands["model"],
                "folder": hands["folder"],
                "mesh": hands["mesh"],
                "skin": hands["skin"],
                "material": hands["material"],
                "vertices": hands["verts"],
                "triangles": hands["tris"],
                "bbox": hands["bbox"],
                "formats": hands["formats"],
                "textures": hands["textures"],
                "bones": len(hands["bones"]),
                "skeleton": config.HANDS_SKELETON_PATH,
                "animations": [
                    {
                        "name": name,
                        "fps": a["fps"],
                        "frames": a["frames"],
                        "duration": a["duration"],
                        "bones": len(a["tracks"]),
                    }
                    for name, a in hands["animations"].items()
                ],
            }
            if hands
            else None
        ),
        "notes": list(config.MANIFEST_NOTES),
    }
    with open(out / "manifest.json", "w") as f:
        json.dump(manifest, f, indent=2)

    base_count = len(manifest_slots)
    optics_count = len(manifest_optics) - 1
    return {
        "base_parts": base_count,
        "optics": optics_count,
        "parts_json": len(parts_json),
        "textures": len(textures.tex_urls),
        "obj_files": len(list(mesh_dir.glob("*.obj"))),
        "mtl_files": len(list(mesh_dir.glob("*.mtl"))),
        "hand_anims": len(hands["animations"]) if hands else 0,
        "hand_bones": len(hands["bones"]) if hands else 0,
        "patch_version": patch_version,
    }
