extends SceneTree
## Builds Godot resources for the Riposte-based first-person viewmodel and
## third-person weapons from the Chrome bake (/tmp/opencode/bake).
## Run: godot --headless --path dockside07 -s res://tools/build_riposte_viewmodel.gd

const BAKE := "/tmp/opencode/bake/"
var _tex_cache := {}
var _pressed_tex := {}

func _initialize() -> void:
	for slot in ["pistol", "ak47", "sniper"]:
		_build_vm(slot)
		_build_tp(slot)
	print("DONE build_riposte_viewmodel")
	quit()

func _load_bytes(name: String) -> PackedByteArray:
	var f := FileAccess.open(BAKE + name, FileAccess.READ)
	if f == null:
		push_error("missing " + BAKE + name)
		return PackedByteArray()
	return f.get_buffer(f.get_length())

func _load_json(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(BAKE + name))

func _fmt(color_key: String) -> Texture2D:
	if _pressed_tex.has(color_key):
		return _pressed_tex[color_key]
	var path := "res://assets/textures/" + color_key
	var t: Texture2D = load(path)
	if t == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img == null:
			push_error("tex load failed " + path)
			return null
		t = ImageTexture.create_from_image(img)
	_pressed_tex[color_key] = t
	return t

func _basis_from_cols(e: Array, off: int) -> Basis:
	# Three Matrix4.elements is column-major: col0 = e[0..2], col1 = e[4..6], col2 = e[8..10]
	return Basis(
		Vector3(e[off + 0], e[off + 1], e[off + 2]),
		Vector3(e[off + 4], e[off + 5], e[off + 6]),
		Vector3(e[off + 8], e[off + 9], e[off + 10])
	)

func _xform_from_elements(e: Array, off: int) -> Transform3D:
	return Transform3D(_basis_from_cols(e, off), Vector3(e[off + 12], e[off + 13], e[off + 14]))

func _make_material(m: Dictionary) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var c: Array = m.color
	mat.albedo_color = Color(c[0], c[1], c[2]).linear_to_srgb()
	mat.roughness = float(m.roughness)
	mat.metallic = float(m.metalness)
	match int(m.side):
		1: mat.cull_mode = BaseMaterial3D.CULL_FRONT
		2: mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_: mat.cull_mode = BaseMaterial3D.CULL_BACK
	if bool(m.transparent):
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.metallic_specular = 0.5
	mat.vertex_color_use_as_albedo = true
	var tk = m.get("texKey")
	if tk != null:
		var t := _fmt("riposte_gear_map.png")
		if t:
			mat.albedo_texture = t
	var nk = m.get("nrmKey")
	if nk != null:
		var nt := _fmt("riposte_gear_normal.png")
		if nt:
			mat.normal_enabled = true
			mat.normal_texture = nt
			mat.normal_scale = 0.8
	if bool(m.get("hasRM", false)):
		var rm := _fmt("riposte_gear_rm.png")
		if rm:
			mat.roughness_texture = rm
			mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
			mat.metalness_texture = rm
			mat.metalness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		mat.roughness = 1.0
		mat.metallic = 1.0
	var em: Array = m.get("emissive", [0, 0, 0])
	if em[0] > 0.001 or em[1] > 0.001 or em[2] > 0.001:
		mat.emission_enabled = true
		mat.emission = Color(em[0], em[1], em[2]).linear_to_srgb()
		mat.emission_energy_multiplier = 1.0
	return mat

func _build_vm(slot: String) -> void:
	var J := _load_json("vm_%s.json" % slot)
	var nb := int(J.nb)
	var bone_parent: Array = J.boneParent
	var muzzle_bone := int(J.muzzleBone)

	var root := Node3D.new()
	root.name = "Viewmodel_" + slot
	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	root.add_child(sk)
	sk.owner = root
	for i in nb:
		sk.add_bone("b%d" % i)
	for i in nb:
		var p := int(bone_parent[i])
		if p >= 0:
			sk.set_bone_parent(i, p)
		sk.set_bone_rest(i, Transform3D.IDENTITY)
	var rest_pos: Array = J.restPos
	var rest_quat: Array = J.restQuat
	var rest_scl: Array = J.restScl
	for i in nb:
		sk.set_bone_pose_position(i, Vector3(rest_pos[i * 3], rest_pos[i * 3 + 1], rest_pos[i * 3 + 2]))
		sk.set_bone_pose_rotation(i, Quaternion(rest_quat[i * 4], rest_quat[i * 4 + 1], rest_quat[i * 4 + 2], rest_quat[i * 4 + 3]))
		sk.set_bone_pose_scale(i, Vector3(rest_scl[i * 3], rest_scl[i * 3 + 1], rest_scl[i * 3 + 2]))

	var mats: Array = J.mats
	var gd_mats: Array = []
	for m in mats:
		gd_mats.append(_make_material(m))

	# unique identity skin: bind slot k -> skeleton bone k, bind pose per surface IBM
	var meshes: Array = J.meshes
	for mi_idx in meshes.size():
		var md: Dictionary = meshes[mi_idx]
		var raw := _load_bytes(md.geoBin)
		var nv := int(md.nverts)
		var nidx := int(md.nidx)
		var off_bytes := 0
		var pos_f := raw.slice(0, nv * 12).to_float32_array()
		off_bytes += nv * 12
		var arrs := []
		arrs.resize(Mesh.ARRAY_MAX)
		var verts := PackedVector3Array()
		verts.resize(nv)
		for v in nv:
			verts[v] = Vector3(pos_f[v * 3], pos_f[v * 3 + 1], pos_f[v * 3 + 2])
		arrs[Mesh.ARRAY_VERTEX] = verts
		if bool(md.hasN):
			var nor_f := raw.slice(off_bytes, off_bytes + nv * 12).to_float32_array()
			off_bytes += nv * 12
			var norms := PackedVector3Array()
			norms.resize(nv)
			for v in nv:
				norms[v] = Vector3(nor_f[v * 3], nor_f[v * 3 + 1], nor_f[v * 3 + 2])
			arrs[Mesh.ARRAY_NORMAL] = norms
		if bool(md.hasUV):
			var uv_f := raw.slice(off_bytes, off_bytes + nv * 8).to_float32_array()
			off_bytes += nv * 8
			var uvs := PackedVector2Array()
			uvs.resize(nv)
			for v in nv:
				uvs[v] = Vector2(uv_f[v * 2], 1.0 - uv_f[v * 2 + 1])
			arrs[Mesh.ARRAY_TEX_UV] = uvs
		var col_size := int(md.colSize)
		if col_size > 0:
			var col_f := raw.slice(off_bytes, off_bytes + nv * col_size * 4).to_float32_array()
			off_bytes += nv * col_size * 4
			var cols := PackedColorArray()
			cols.resize(nv)
			for v in nv:
				if col_size == 4:
					cols[v] = Color(col_f[v * 4], col_f[v * 4 + 1], col_f[v * 4 + 2], col_f[v * 4 + 3])
				else:
					cols[v] = Color(col_f[v * 3], col_f[v * 3 + 1], col_f[v * 3 + 2], 1.0)
			arrs[Mesh.ARRAY_COLOR] = cols
		var bones_f := raw.slice(off_bytes, off_bytes + nv * 16).to_float32_array()
		off_bytes += nv * 16
		var weights_f := raw.slice(off_bytes, off_bytes + nv * 16).to_float32_array()
		off_bytes += nv * 16
		var bones_i := PackedInt32Array()
		bones_i.resize(nv * 4)
		for k in nv * 4:
			bones_i[k] = int(bones_f[k])
		var weights_p := PackedFloat32Array(weights_f)
		arrs[Mesh.ARRAY_BONES] = bones_i
		arrs[Mesh.ARRAY_WEIGHTS] = weights_p
		var idx_i := PackedInt32Array()
		idx_i.resize(nidx)
		for k in nidx:
			idx_i[k] = raw.decode_u32(off_bytes + k * 4)
		arrs[Mesh.ARRAY_INDEX] = idx_i
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
		var mat_idx := int(md.mat)
		am.surface_set_material(0, gd_mats[mat_idx])
		var mi := MeshInstance3D.new()
		mi.name = str(md.nodeName)
		mi.mesh = am
		mi.skeleton = NodePath("../Skeleton3D")
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-2.5, -2.5, -2.5), Vector3(5, 5, 5))
		var skin := Skin.new()
		skin.set_bind_count(nb)
		var ibm: Array = md.ibm
		for k in nb:
			skin.set_bind_bone(k, k)
			skin.set_bind_pose(k, _xform_from_elements(ibm, k * 16))
		mi.skin = skin
		root.add_child(mi)
		mi.owner = root

	root.set_meta("muzzle_bone", muzzle_bone)
	root.set_meta("slot", slot)

	var ps := PackedScene.new()
	ps.pack(root)
	var save_err := ResourceSaver.save(ps, "res://assets/models/riposte_vm_%s.res" % slot, ResourceSaver.FLAG_COMPRESS)
	print("saved vm ", slot, " err=", save_err, " bones=", nb, " meshes=", meshes.size())

	# --- animations ---
	var lib := AnimationLibrary.new()
	var clips: Array = J.clips
	for c in clips:
		var cname: String = c.name
		var nFrames := int(c.nFrames)
		var dur := float(c.dur)
		var tracks: Array = c.tracks
		var raw := _load_bytes(c.bin)
		var total_floats := raw.size() / 4
		var fl := raw.to_float32_array()
		var fp := 0
		var anim := Animation.new()
		anim.length = dur
		if bool(c.loop):
			anim.loop_mode = Animation.LOOP_LINEAR
		else:
			anim.loop_mode = Animation.LOOP_NONE
		for i in nb:
			var tr: Array = tracks[i]
			# POSITION
			var cp := int(fl[fp]); fp += 1
			var tpos := anim.add_track(Animation.TYPE_POSITION_3D)
			anim.track_set_path(tpos, NodePath("Skeleton3D:b%d" % i))
			anim.track_set_interpolation_type(tpos, Animation.INTERPOLATION_LINEAR)
			if cp == 1:
				anim.position_track_insert_key(tpos, 0.0, Vector3(fl[fp], fl[fp + 1], fl[fp + 2]))
			else:
				for f in cp:
					var t := dur * float(f) / float(cp - 1)
					var b := fp + f * 3
					anim.position_track_insert_key(tpos, t, Vector3(fl[b], fl[b + 1], fl[b + 2]))
			fp += cp * 3
			# ROTATION
			var cq := int(fl[fp]); fp += 1
			var trot := anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(trot, NodePath("Skeleton3D:b%d" % i))
			anim.track_set_interpolation_type(trot, Animation.INTERPOLATION_LINEAR)
			if cq == 1:
				anim.rotation_track_insert_key(trot, 0.0, Quaternion(fl[fp], fl[fp + 1], fl[fp + 2], fl[fp + 3]))
			else:
				for f in cq:
					var t := dur * float(f) / float(cq - 1)
					var b := fp + f * 4
					anim.rotation_track_insert_key(trot, t, Quaternion(fl[b], fl[b + 1], fl[b + 2], fl[b + 3]))
			fp += cq * 4
			# SCALE
			var cs := int(fl[fp]); fp += 1
			var tscl := anim.add_track(Animation.TYPE_SCALE_3D)
			anim.track_set_path(tscl, NodePath("Skeleton3D:b%d" % i))
			anim.track_set_interpolation_type(tscl, Animation.INTERPOLATION_LINEAR)
			if cs == 1:
				anim.scale_track_insert_key(tscl, 0.0, Vector3(fl[fp], fl[fp + 1], fl[fp + 2]))
			else:
				for f in cs:
					var t := dur * float(f) / float(cs - 1)
					var b := fp + f * 3
					anim.scale_track_insert_key(tscl, t, Vector3(fl[b], fl[b + 1], fl[b + 2]))
			fp += cs * 3
		if fp != total_floats:
			push_error("clip float mismatch %s/%s: %d vs %d" % [slot, cname, fp, total_floats])
		lib.add_animation(cname, anim)
	var lerr := ResourceSaver.save(lib, "res://assets/animations/riposte_%s_anims.res" % slot, ResourceSaver.FLAG_COMPRESS)
	print("saved anims ", slot, " err=", lerr, " clips=", clips.size())

func _build_tp(slot: String) -> void:
	var J := _load_json("tp_%s.json" % slot)
	var root := Node3D.new()
	root.name = "Model"
	var mats: Array = J.mats
	var gd_mats: Array = []
	for m in mats:
		var mat := StandardMaterial3D.new()
		var c: Array = m.color
		mat.albedo_color = Color(c[0], c[1], c[2]).linear_to_srgb()
		mat.roughness = clampf(float(m.roughness), 0.25, 0.9)
		mat.metallic = float(m.metalness)
		match int(m.side):
			1: mat.cull_mode = BaseMaterial3D.CULL_FRONT
			2: mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			_: mat.cull_mode = BaseMaterial3D.CULL_BACK
		gd_mats.append(mat)
	var meshes: Array = J.meshes
	var min_z := 1e9
	var max_z := -1e9
	for md_i in meshes.size():
		var md: Dictionary = meshes[md_i]
		var raw := _load_bytes(md.bin)
		var nv := int(md.nv)
		var nidx := int(md.nidx)
		var ob := 0
		var pos_f := raw.slice(0, nv * 12).to_float32_array(); ob += nv * 12
		var nor_f := raw.slice(ob, ob + nv * 12).to_float32_array(); ob += nv * 12
		var arrs := []
		arrs.resize(Mesh.ARRAY_MAX)
		var vs := PackedVector3Array(); vs.resize(nv)
		for v in nv:
			var p := Vector3(pos_f[v * 3], pos_f[v * 3 + 1], pos_f[v * 3 + 2])
			vs[v] = p
			if p.z < min_z: min_z = p.z
			if p.z > max_z: max_z = p.z
		arrs[Mesh.ARRAY_VERTEX] = vs
		var ns := PackedVector3Array(); ns.resize(nv)
		for v in nv:
			ns[v] = Vector3(nor_f[v * 3], nor_f[v * 3 + 1], nor_f[v * 3 + 2])
		arrs[Mesh.ARRAY_NORMAL] = ns
		if bool(md.hasUV):
			var uv_f := raw.slice(ob, ob + nv * 8).to_float32_array(); ob += nv * 8
			var uvs := PackedVector2Array(); uvs.resize(nv)
			for v in nv:
				uvs[v] = Vector2(uv_f[v * 2], 1.0 - uv_f[v * 2 + 1])
			arrs[Mesh.ARRAY_TEX_UV] = uvs
		if int(md.colSize) > 0:
			var cs := int(md.colSize)
			var col_f := raw.slice(ob, ob + nv * cs * 4).to_float32_array(); ob += nv * cs * 4
			var cols := PackedColorArray(); cols.resize(nv)
			for v in nv:
				cols[v] = Color(col_f[v * 3], col_f[v * 3 + 1], col_f[v * 3 + 2], 1.0)
			arrs[Mesh.ARRAY_COLOR] = cols
		var idx_i := PackedInt32Array(); idx_i.resize(nidx)
		for k in nidx: idx_i[k] = raw.decode_u32(ob + k * 4)
		arrs[Mesh.ARRAY_INDEX] = idx_i
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
		var mat: StandardMaterial3D = gd_mats[int(md.mat)].duplicate()
		if int(md.colSize) > 0:
			mat.vertex_color_use_as_albedo = true
		am.surface_set_material(0, mat)
		var mi := MeshInstance3D.new()
		mi.name = "part_%d" % md_i
		mi.mesh = am
		root.add_child(mi)
		mi.owner = root
	var mz: Array = J.muzzle
	var marker := Marker3D.new()
	marker.name = "Muzzle"
	marker.position = Vector3(mz[0], mz[1], mz[2])
	root.add_child(marker)
	marker.owner = root
	var raw_len := max_z - min_z
	root.set_meta("raw_len", raw_len)
	root.set_meta("muzzle", marker.position)
	var ps := PackedScene.new()
	ps.pack(root)
	var err := ResourceSaver.save(ps, "res://assets/models/riposte_w_%s.res" % slot, ResourceSaver.FLAG_COMPRESS)
	print("saved tp ", slot, " err=", err, " raw_len=", raw_len, " muzzle=", marker.position)
