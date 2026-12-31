extends SceneTree
## Builds res://assets/models/soldier_poly.res from the PolyMolly "soldier"
## character (Poly Molly Free License v1.2, https://polymolly.dev).
##
## The downloaded GLB is intentionally NOT committed to this repository (the
## licence allows shipping the character inside a finished game, but not
## handing out the source files themselves). Place it at
## tools/source/poly_soldier/poly_soldier.glb, or point POLY_SOLDIER_GLB at it.
##
## The output is a single self-contained compressed PackedScene:
##   SoldierPoly (Node3D)
##     Skeleton (Skeleton3D, 25 mixamorig_* bones)
##       Body (MeshInstance3D, all 20 parts merged into one skinned surface)
##     AnimationPlayer (37 clips, paths relative to the scene root)
##
## Besides the original idle / jump / death clips it bakes 8-way directional
## locomotion sets (fwd, fwd_l, left, back_l, back, back_r, right, fwd_r) for
## walk, run, jog and sprint from the forward cycles:
##   - forward/strafe/diagonal cycles: yaw the lower body toward the movement
##     direction (hips + optional residual leg swing-plane yaw) and counter-
##     rotate the spine so the torso still faces forward;
##   - backpedal cycles: time-reverse the forward cycle (the spine keeps
##     facing forward), with an optional +/-45 deg lower-body yaw for the
##     backward diagonals;
##   - a small lateral lean is added on strafes/diagonals.
## Each locomotion clip stores meta "speed_mps" (ground speed where the
## planted foot does not slide), measured from foot-contact motion, so the
## runtime can scale AnimationPlayer.speed_scale to the actual move speed.
##
## Run: godot --headless --path dockside07 -s res://tools/build_poly_soldier.gd

const OUT_PATH := "res://assets/models/soldier_poly.res"
const SRC_NOTE := "PolyMolly 'soldier' character, Poly Molly Free License v1.2, https://polymolly.dev"
const FPS := 30.0

const DIR_ORDER := ["fwd", "fwd_l", "left", "back_l", "back", "back_r", "right", "fwd_r"]
# total_yaw: stride plane rotation around +Y; hips_yaw: part of it applied to
# the pelvis (the rest rotates the upper legs at the hip joints); reverse:
# play the forward cycle backwards (backpedal); roll: torso lean into strafe.
const DIR_DEFS := {
	"fwd": {"total_yaw": 0.0, "hips_yaw": 0.0, "reverse": false, "roll": 0.0},
	"fwd_l": {"total_yaw": 45.0, "hips_yaw": 45.0, "reverse": false, "roll": 4.0},
	"left": {"total_yaw": 90.0, "hips_yaw": 60.0, "reverse": false, "roll": 6.0},
	"back_l": {"total_yaw": -45.0, "hips_yaw": -45.0, "reverse": true, "roll": 0.0},
	"back": {"total_yaw": 0.0, "hips_yaw": 0.0, "reverse": true, "roll": 0.0},
	"back_r": {"total_yaw": 45.0, "hips_yaw": 45.0, "reverse": true, "roll": 0.0},
	"right": {"total_yaw": -90.0, "hips_yaw": -60.0, "reverse": false, "roll": -6.0},
	"fwd_r": {"total_yaw": -45.0, "hips_yaw": -45.0, "reverse": false, "roll": -4.0},
}
const GAITS := ["walk", "run", "jog", "sprint"]
const COUNTER := 0.95
const BONES := [
	"mixamorig_Hips", "mixamorig_Spine", "mixamorig_Spine1", "mixamorig_Spine2",
	"mixamorig_Neck", "mixamorig_Head",
	"mixamorig_LeftShoulder", "mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand",
	"mixamorig_RightShoulder", "mixamorig_RightArm", "mixamorig_RightForeArm", "mixamorig_RightHand",
	"mixamorig_LeftUpLeg", "mixamorig_LeftLeg", "mixamorig_LeftFoot", "mixamorig_LeftToeBase",
	"mixamorig_RightUpLeg", "mixamorig_RightLeg", "mixamorig_RightFoot", "mixamorig_RightToeBase",
]
const PASSTHROUGH := ["idle", "jump_start", "jump_air", "jump_land", "death"]
const LOOPING_EXTRA := ["idle"]

var _hips_rest := Vector3.ZERO


func _initialize() -> void:
	_run()


func _find_source() -> String:
	var env := OS.get_environment("POLY_SOLDIER_GLB")
	var candidates: Array[String] = []
	if env != "":
		candidates.append(env)
	candidates.append(ProjectSettings.globalize_path("res://tools/source/poly_soldier/poly_soldier.glb"))
	for p in candidates:
		if FileAccess.file_exists(p):
			return p
	return ""


func _embed_tex(src: Texture2D) -> PortableCompressedTexture2D:
	if src == null:
		return null
	var img: Image = src.get_image()
	if img == null:
		push_error("cannot read texture image")
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var tex := PortableCompressedTexture2D.new()
	tex.keep_compressed_buffer = true
	tex.create_from_image(img, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	return tex


func _build_material(src_mat: StandardMaterial3D) -> StandardMaterial3D:
	var mat: StandardMaterial3D = src_mat.duplicate()
	mat.resource_name = "PolySoldierMat"
	mat.albedo_texture = _embed_tex(src_mat.albedo_texture)
	if src_mat.emission_enabled and src_mat.emission_texture != null:
		mat.emission_texture = _embed_tex(src_mat.emission_texture)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.roughness = 0.9
	return mat


func _merge_meshes(src_root: Node) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	var src_mat: StandardMaterial3D = null
	var parts := 0
	for mi in src_root.find_children("*", "MeshInstance3D", true, false):
		var mesh := mi.mesh as ArrayMesh
		if mesh == null:
			continue
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			if src_mat == null:
				var m = mesh.surface_get_material(s)
				if m is StandardMaterial3D:
					src_mat = m
			var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			var suv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			var sb: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var sw: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			var base := verts.size()
			verts.append_array(sv)
			normals.append_array(sn)
			uvs.append_array(suv)
			bones.append_array(sb)
			weights.append_array(sw)
			var si = arr[Mesh.ARRAY_INDEX]
			if si != null and si.size() > 0:
				var sidx: PackedInt32Array = si
				for ii in sidx:
					indices.append(base + ii)
			else:
				for ii in sv.size():
					indices.append(base + ii)
			parts += 1
	if src_mat == null:
		push_error("no StandardMaterial3D found in source")
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_INDEX] = indices
	var out_mesh := ArrayMesh.new()
	out_mesh.resource_name = "SoldierPolyBody"
	out_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	out_mesh.surface_set_material(0, _build_material(src_mat))
	print("merged parts=", parts, " verts=", verts.size(), " tris=", indices.size() / 3, " bones/vert=", bones.size() / maxi(verts.size(), 1))
	return out_mesh


func _build_skeleton(src_sk: Skeleton3D) -> Skeleton3D:
	var sk := Skeleton3D.new()
	sk.name = "Skeleton"
	for i in src_sk.get_bone_count():
		sk.add_bone(src_sk.get_bone_name(i))
	for i in src_sk.get_bone_count():
		sk.set_bone_parent(i, src_sk.get_bone_parent(i))
		sk.set_bone_rest(i, src_sk.get_bone_rest(i))
	if sk.has_method("reset_bone_poses"):
		sk.reset_bone_poses()
	return sk


func _build_skin(sk: Skeleton3D) -> Skin:
	var skin := Skin.new()
	skin.resource_name = "SoldierPolySkin"
	var nb := sk.get_bone_count()
	skin.set_bind_count(nb)
	for i in nb:
		skin.set_bind_bone(i, i)
		skin.set_bind_name(i, sk.get_bone_name(i))
		skin.set_bind_pose(i, sk.get_bone_global_rest(i).affine_inverse())
	return skin


func _track_bone(a: Animation, ti: int) -> String:
	var p := str(a.track_get_path(ti))
	var c := p.rfind(":")
	return p.substr(c + 1) if c >= 0 else p


func _out_path(bone: String) -> String:
	return "Skeleton:" + bone


func _clone_anim(src: Animation, loop_mode: Animation.LoopMode) -> Animation:
	var src_rot := {}
	var src_pos := {}
	for ti in src.get_track_count():
		var bone := _track_bone(src, ti)
		if src.track_get_type(ti) == Animation.TYPE_ROTATION_3D:
			src_rot[bone] = ti
		elif src.track_get_type(ti) == Animation.TYPE_POSITION_3D:
			src_pos[bone] = ti
	var out := Animation.new()
	out.length = src.length
	out.loop_mode = loop_mode
	for bone in BONES:
		var nt := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(nt, _out_path(bone))
		if src_rot.has(bone):
			var ti: int = src_rot[bone]
			out.track_set_interpolation_type(nt, src.track_get_interpolation_type(ti))
			out.track_set_interpolation_loop_wrap(nt, src.track_get_interpolation_loop_wrap(ti))
			for k in src.track_get_key_count(ti):
				out.rotation_track_insert_key(nt, src.track_get_key_time(ti, k), src.track_get_key_value(ti, k))
		else:
			out.rotation_track_insert_key(nt, 0.0, Quaternion.IDENTITY)
	var opos := out.add_track(Animation.TYPE_POSITION_3D)
	out.track_set_path(opos, _out_path("mixamorig_Hips"))
	if src_pos.has("mixamorig_Hips"):
		var pi: int = src_pos["mixamorig_Hips"]
		out.track_set_interpolation_type(opos, src.track_get_interpolation_type(pi))
		out.track_set_interpolation_loop_wrap(opos, src.track_get_interpolation_loop_wrap(pi))
		for k in src.track_get_key_count(pi):
			out.position_track_insert_key(opos, src.track_get_key_time(pi, k), src.track_get_key_value(pi, k))
	else:
		out.position_track_insert_key(opos, 0.0, _hips_rest)
	return out


func _derive_anim(src: Animation, total_yaw_deg: float, hips_yaw_deg: float, reverse: bool, roll_deg: float) -> Animation:
	var dur := src.length
	var n := maxi(2, int(round(dur * FPS)))
	var step := dur / float(n)
	var out := Animation.new()
	out.length = dur
	out.loop_mode = Animation.LOOP_LINEAR
	var src_rot := {}
	var pos_track := -1
	for ti in src.get_track_count():
		var ttype := src.track_get_type(ti)
		if ttype == Animation.TYPE_ROTATION_3D:
			src_rot[_track_bone(src, ti)] = ti
		elif ttype == Animation.TYPE_POSITION_3D:
			pos_track = ti if _track_bone(src, ti) == "mixamorig_Hips" else pos_track
	var out_tracks := {}
	for bone in BONES:
		var oti := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(oti, _out_path(bone))
		out.track_set_interpolation_type(oti, Animation.INTERPOLATION_LINEAR)
		out.track_set_interpolation_loop_wrap(oti, true)
		out_tracks[bone] = oti
	var opos := out.add_track(Animation.TYPE_POSITION_3D)
	out.track_set_path(opos, _out_path("mixamorig_Hips"))
	out.track_set_interpolation_type(opos, Animation.INTERPOLATION_LINEAR)
	out.track_set_interpolation_loop_wrap(opos, true)

	var q_hips_yaw := Quaternion(Vector3.UP, deg_to_rad(hips_yaw_deg))
	var q_torso_follow := Quaternion(Vector3.UP, deg_to_rad(hips_yaw_deg * (1.0 - COUNTER)))
	var q_leg_res := Quaternion(Vector3.UP, deg_to_rad(total_yaw_deg - hips_yaw_deg))
	var q_lean := Quaternion(Vector3(0.0, 0.0, 1.0), deg_to_rad(-roll_deg))
	var leg_extra := absf(total_yaw_deg - hips_yaw_deg) > 0.001
	var prev := {}
	for f in range(n + 1):
		var t_out := f * step
		var t_src := t_out
		if reverse:
			t_src = 0.0 if (f == 0 or f == n) else fposmod(dur - t_out, dur)
		t_src = clampf(t_src, 0.0, dur)
		var qh: Quaternion = _src_rot(src, src_rot, "mixamorig_Hips", t_src)
		var qs: Quaternion = _src_rot(src, src_rot, "mixamorig_Spine", t_src)
		var qh_new := q_hips_yaw * qh
		var qs_glob_new := q_lean * q_torso_follow * (qh * qs)
		var qs_local_new := qh_new.inverse() * qs_glob_new
		var q_leg_extra := qh.inverse() * q_leg_res * qh
		for bone in BONES:
			var q: Quaternion = _src_rot(src, src_rot, bone, t_src)
			if bone == "mixamorig_Hips":
				q = qh_new
			elif bone == "mixamorig_Spine":
				q = qs_local_new
			elif leg_extra and (bone == "mixamorig_LeftUpLeg" or bone == "mixamorig_RightUpLeg"):
				q = q_leg_extra * q
			q = q.normalized()
			if prev.has(bone) and q.dot(prev[bone]) < 0.0:
				q = -q
			prev[bone] = q
			out.rotation_track_insert_key(out_tracks[bone], t_out, q)
		var p := _hips_rest
		if pos_track >= 0:
			p = src.position_track_interpolate(pos_track, t_src)
		out.position_track_insert_key(opos, t_out, p)
	return out


func _src_rot(src: Animation, src_rot: Dictionary, bone: String, t: float) -> Quaternion:
	if src_rot.has(bone):
		return src.rotation_track_interpolate(src_rot[bone], t)
	return Quaternion.IDENTITY


func _measure_speed(ap: AnimationPlayer, sk: Skeleton3D, clip: String) -> float:
	var a := ap.get_animation(clip)
	if a == null:
		return 1.0
	var dur := a.length
	ap.play(clip)
	ap.pause()
	ap.seek(0.0, true)
	var samples := []
	var n := 120
	for i in range(n + 1):
		var t := dur * float(i) / float(n)
		ap.seek(t, true)
		var lf := sk.get_bone_global_pose(sk.find_bone("mixamorig_LeftFoot")).origin
		var rf := sk.get_bone_global_pose(sk.find_bone("mixamorig_RightFoot")).origin
		samples.append([lf, rf])
	var miny := 99.0
	for s in samples:
		miny = minf(miny, minf(s[0].y, s[1].y))
	var speeds := []
	var dt := dur / float(n)
	for i in n:
		for fi in 2:
			var pa: Vector3 = samples[i][fi]
			var pb: Vector3 = samples[i + 1][fi]
			if pa.y < miny + 0.012 and pb.y < miny + 0.012:
				var vz := (pb.z - pa.z) / dt
				if vz < -0.5:
					speeds.append(-vz)
	if speeds.is_empty():
		return 1.0
	speeds.sort()
	return snappedf(speeds[speeds.size() / 2], 0.01)


func _run() -> void:
	var src_path := _find_source()
	if src_path == "":
		push_error("PolyMolly soldier GLB not found; set POLY_SOLDIER_GLB or place it at tools/source/poly_soldier/poly_soldier.glb")
		quit(1)
		return
	print("source: ", src_path)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(src_path, state)
	if err != OK:
		push_error("GLTF load failed: %d" % err)
		quit(1)
		return
	var src := doc.generate_scene(state) as Node3D
	root.add_child(src)
	await process_frame
	var src_sk: Skeleton3D = src.find_children("*", "Skeleton3D", true, false)[0]
	var src_ap: AnimationPlayer = src.find_children("*", "AnimationPlayer", true, false)[0]
	_hips_rest = src_sk.get_bone_rest(src_sk.find_bone("mixamorig_Hips")).origin

	# Measure natural ground speeds of the forward cycles from foot contact.
	var speeds := {}
	for gait in GAITS:
		speeds[gait] = _measure_speed(src_ap, src_sk, gait)
		print("speed ", gait, " = ", speeds[gait], " m/s (dur=", snappedf(src_ap.get_animation(gait).length, 0.001), ")")

	# Build the compact merged scene.
	var scene_root := Node3D.new()
	scene_root.name = "SoldierPoly"
	var sk := _build_skeleton(src_sk)
	scene_root.add_child(sk)
	sk.owner = scene_root
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = _merge_meshes(src)
	body.skin = _build_skin(sk)
	body.skeleton = NodePath("..")
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	sk.add_child(body)
	body.owner = scene_root

	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	scene_root.add_child(ap)
	ap.owner = scene_root
	ap.root_node = NodePath("..")
	var lib := AnimationLibrary.new()
	lib.resource_name = "SoldierPolyAnims"

	# Pass-through clips: idle + jump chain + death.
	for cname in PASSTHROUGH:
		if not src_ap.has_animation(cname):
			push_error("missing source clip " + cname)
			continue
		var loop_mode := Animation.LOOP_LINEAR if cname in LOOPING_EXTRA else Animation.LOOP_NONE
		var a := _clone_anim(src_ap.get_animation(cname), loop_mode)
		a.resource_name = cname
		lib.add_animation(cname, a)
	# 8-way directional locomotion for each gait.
	for gait in GAITS:
		var src_a: Animation = src_ap.get_animation(gait)
		if src_a == null:
			push_error("missing source gait " + gait)
			continue
		for dname in DIR_ORDER:
			var d: Dictionary = DIR_DEFS[dname]
			var cname := "%s_%s" % [gait, dname]
			var a := _derive_anim(src_a, float(d.total_yaw), float(d.hips_yaw), bool(d.reverse), float(d.roll))
			a.resource_name = cname
			a.set_meta("speed_mps", float(speeds[gait]))
			a.set_meta("gait", gait)
			a.set_meta("dir", dname)
			lib.add_animation(cname, a)
	ap.add_animation_library("", lib)
	scene_root.set_meta("source", SRC_NOTE)
	scene_root.set_meta("license", "Poly Molly Free License v1.2")
	scene_root.set_meta("natural_speeds", speeds)
	scene_root.set_meta("dir_order", DIR_ORDER)

	root.remove_child(src)
	src.free()

	var ps := PackedScene.new()
	var perr := ps.pack(scene_root)
	if perr != OK:
		push_error("pack failed: %d" % perr)
		quit(1)
		return
	var serr := ResourceSaver.save(ps, OUT_PATH, ResourceSaver.FLAG_COMPRESS)
	var f := FileAccess.open(OUT_PATH, FileAccess.READ)
	print("saved ", OUT_PATH, " err=", serr, " bytes=", f.get_length() if f else -1, " clips=", lib.get_animation_list().size())
	scene_root.free()
	quit(0 if serr == OK else 1)
