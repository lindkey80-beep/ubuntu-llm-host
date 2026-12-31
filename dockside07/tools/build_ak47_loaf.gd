extends SceneTree
## Converts the CC0 OpenGameArt "AK" model by loafbrr_1 (CC0 1.0) into two
## self-contained Godot meshes aligned to the Riposte AK-47 viewmodel gun
## space (barrel -Z, origin at grip, bbox matched to the baked Riposte AK):
##   res://assets/models/ak47_loaf_body.res  (rifle body + bolt/lock/trigger)
##   res://assets/models/ak47_loaf_mag.res   (separate detachable magazine)
## Each mesh embeds its PBR material and PortableCompressedTexture2D maps
## (albedo, normal, RMAO) so it works without editor-imported textures.
## Run: godot --headless --path dockside07 -s res://tools/build_ak47_loaf.gd

const SRC_OBJ := "res://tools/source/ak47_loaf/ak47_loaf.obj"
const SRC_DIR := "res://tools/source/ak47_loaf/"
const OUT_BODY := "res://assets/models/ak47_loaf_body.res"
const OUT_MAG := "res://assets/models/ak47_loaf_mag.res"

# Model space (+X muzzle, +Y up, +Z right) -> Riposte gun space (-Z muzzle).
# Uniform scale and offsets match the baked Riposte AK-47 body extents
# (stock +0.297, muzzle -0.582, front sight +0.088).
const S := 0.9859597398
const TY := -0.0611207589
const TZ := 0.0246101347

const BODY_PARTS := ["Body", "Bolt", "Lock", "Trigger"]
const MAG_PARTS := ["Magazine"]

func _xform(v: Vector3) -> Vector3:
	# rotate +90 deg around Y: (x, y, z) -> (z, y, -x), then scale/offset
	return Vector3(v.z * S, v.y * S + TY, -v.x * S + TZ)

func _xform_dir(v: Vector3) -> Vector3:
	# same +90 deg Y rotation for directions/normals (no translation/scale)
	return Vector3(v.z, v.y, -v.x).normalized()

func _make_tex(path: String) -> PortableCompressedTexture2D:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		push_error("cannot load " + path)
		return null
	# Runtime maps are capped at 512px (source PNGs are 1024px) to stay compact
	# on low-spec hardware; embedded lossless + mipmapped.
	img.resize(512, 512, Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	var tex := PortableCompressedTexture2D.new()
	tex.keep_compressed_buffer = true
	tex.create_from_image(img, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	return tex

func _make_material(set_dir: String) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _make_tex(SRC_DIR + set_dir + "/" + set_dir + "_Albedo.png")
	mat.normal_enabled = true
	mat.normal_texture = _make_tex(SRC_DIR + set_dir + "/" + set_dir + "_Normal.png")
	var rmao := _make_tex(SRC_DIR + set_dir + "/" + set_dir + "_RMAO.png")
	mat.roughness = 1.0
	mat.roughness_texture = rmao
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.metallic = 1.0
	mat.metallic_texture = rmao
	mat.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	mat.ao_enabled = true
	mat.ao_texture = rmao
	mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	return mat

func _parse_obj(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot open " + path)
		return {}
	var pos: Array = []
	var uv: Array = []
	var nrm: Array = []
	var parts := {}
	var cur := {}
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.begins_with("o "):
			var nm := line.substr(2).strip_edges()
			cur = {
				"name": nm,
				"v0": pos.size(), "t0": uv.size(), "n0": nrm.size(),
				"vcount": 0, "tcount": 0, "ncount": 0,
				"faces": [],
			}
			parts[nm] = cur
		elif line.begins_with("v "):
			var p := line.split(" ", false)
			pos.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
			cur["vcount"] += 1
		elif line.begins_with("vt "):
			var p := line.split(" ", false)
			uv.append(Vector2(float(p[1]), float(p[2])))
			cur["tcount"] += 1
		elif line.begins_with("vn "):
			var p := line.split(" ", false)
			nrm.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
			cur["ncount"] += 1
		elif line.begins_with("f "):
			var p := line.split(" ", false)
			var idx: Array = []
			for k in range(1, p.size()):
				var s := p[k].split("/")
				var vi := int(s[0]) - 1 - int(cur["v0"])
				var ti := (int(s[1]) - 1 - int(cur["t0"])) if s.size() > 1 and s[1] != "" else vi
				var ni := (int(s[2]) - 1 - int(cur["n0"])) if s.size() > 2 and s[2] != "" else vi
				idx.append(Vector3i(vi, ti, ni))
			for k in range(1, idx.size() - 1):
				cur["faces"].append([idx[0], idx[k], idx[k + 1]])
	return {"pos": pos, "uv": uv, "nrm": nrm, "parts": parts}

func _build_mesh(data: Dictionary, names: Array, mat: Material, mesh_name: String) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pos: Array = data["pos"]
	var uv: Array = data["uv"]
	var nrm: Array = data["nrm"]
	var parts: Dictionary = data["parts"]
	var voff := 0
	var tris := 0
	for nm in names:
		if not parts.has(nm):
			push_error("missing OBJ part " + nm)
			continue
		var part: Dictionary = parts[nm]
		var v0: int = part["v0"]
		var t0: int = part["t0"]
		var n0: int = part["n0"]
		var idx_map := {}
		var counter := 0
		for fc in part["faces"]:
			for corner in fc:
				if not idx_map.has(corner):
					idx_map[corner] = counter
					counter += 1
					st.set_normal(_xform_dir(nrm[n0 + corner.z] as Vector3))
					st.set_uv(uv[t0 + corner.y])
					st.add_vertex(_xform(pos[v0 + corner.x]))
		for fc in part["faces"]:
			var a: int = voff + int(idx_map[fc[0]])
			var b: int = voff + int(idx_map[fc[1]])
			var c: int = voff + int(idx_map[fc[2]])
			# glTF/OBJ is CCW; Godot front faces are clockwise.
			st.add_index(a)
			st.add_index(c)
			st.add_index(b)
			tris += 1
		voff += counter
	st.generate_tangents()
	st.set_material(mat)
	var mesh := st.commit()
	mesh.resource_name = mesh_name
	print(mesh_name, " verts=", voff, " tris=", tris)
	return mesh

func _initialize() -> void:
	var data := _parse_obj(SRC_OBJ)
	if data.is_empty():
		quit(1)
		return
	var body_mat := _make_material("AK_2")
	body_mat.resource_name = "AK47LoafBodyMat"
	var mag_mat := _make_material("Ammunition")
	mag_mat.resource_name = "AK47LoafMagMat"
	var body := _build_mesh(data, BODY_PARTS, body_mat, "AK47LoafBody")
	var mag := _build_mesh(data, MAG_PARTS, mag_mat, "AK47LoafMag")
	var src_note := "AK by loafbrr_1, CC0 1.0, https://opengameart.org/content/ak"
	for mesh in [body, mag]:
		mesh.set_meta("source", src_note)
	var e1 := ResourceSaver.save(body, OUT_BODY, ResourceSaver.FLAG_COMPRESS)
	var e2 := ResourceSaver.save(mag, OUT_MAG, ResourceSaver.FLAG_COMPRESS)
	print("body aabb=", body.get_aabb(), " surfaces=", body.get_surface_count(), " err=", e1)
	print("mag  aabb=", mag.get_aabb(), " surfaces=", mag.get_surface_count(), " err=", e2)
	for p in [OUT_BODY, OUT_MAG]:
		var f := FileAccess.open(p, FileAccess.READ)
		print("saved ", p, " bytes=", f.get_length() if f else -1)
	quit(0 if e1 == OK and e2 == OK else 1)
