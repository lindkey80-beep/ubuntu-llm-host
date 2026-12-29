extends Node3D
## First-person weapon viewmodel for DOCKSIDE 07.
##
## Hierarchy (all procedural, attached to the player camera):
##   ViewModel
##   ├─ Sway            script: mouse-look sway + position lead
##   │  └─ Play         AnimationPlayer target: idle / walk / sprint / fire / reload / draw
##   │     └─ Ads       script: hip → aim-down-sights pose blend
##   │        └─ Mount  script: spring recoil kick
##   │           ├─ Gun_pistol / Gun_ak47 / Gun_sniper
##   │           │   ├─ Model (normalised GLB, origin at grip, barrel -Z)
##   │           │   ├─ RightArm (blocky hand + team sleeve)
##   │           │   └─ LeftSupport/LeftHand (animated off-hand)
##   │           └─ MuzzleFlash
##   └─ Anim            AnimationPlayer with pistol/ak47/sniper libraries

const WA = preload("res://scripts/weapon_assets.gd")

var sway_root: Node3D
var play_root: Node3D
var ads_root: Node3D
var mount_root: Node3D
var anim: AnimationPlayer
var flash_root: Node3D
var holders := {}
var muzzles := {}
var weapon := "pistol"
var ads_target := false
var ads_weight := 0.0
var _sway := Vector2.ZERO
var _sway_target := Vector2.ZERO
var _recoil := Vector3.ZERO
var _recoil_vel := Vector3.ZERO
var _flash_t := 0.0
var _clip := "idle"
var _oneshot := ""
var _want_clip := "idle"
var _speed := 0.0
var _grounded := true
var _sleeve_main: StandardMaterial3D
var _sleeve_dark: StandardMaterial3D
var _glove_mat: StandardMaterial3D
var _sleeve_mat: StandardMaterial3D
var _hand_mat: StandardMaterial3D
var _flash_scale := 1.0
var _weapon_index := 0

# Riposte: Frontline first-person hand frames (MIT, see assets/models/LICENSE-RIPOSTE-MIT.txt).
# Hand local space: palm at origin, fingers along -Z, back of hand +Y, thumb toward side * X.
var _hand_r_basis := Basis(Vector3(0.0, -0.9461, 0.324), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.324, 0.9461)).orthonormalized()
var _hand_rp_basis := Basis(Vector3(0.0, -0.976, 0.218), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.218, 0.976)).orthonormalized()
var _hand_l_basis := Basis(Vector3(-0.4606, 0.2824, -0.8415), Vector3(-0.1148, -0.959, -0.259), Vector3(-0.8801, -0.0227, 0.4742)).orthonormalized()
var _hand_lp_basis := Basis(Vector3(0.0, 0.976, -0.218), Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 0.218, 0.976)).orthonormalized()


func setup() -> void:
	sway_root = Node3D.new()
	sway_root.name = "Sway"
	add_child(sway_root)
	play_root = Node3D.new()
	play_root.name = "Play"
	sway_root.add_child(play_root)
	ads_root = Node3D.new()
	ads_root.name = "Ads"
	play_root.add_child(ads_root)
	mount_root = Node3D.new()
	mount_root.name = "Mount"
	ads_root.add_child(mount_root)

	_sleeve_main = _mat(WA.TEAM_COLORS.ALPHA.main.darkened(0.18), 0.94)
	_sleeve_dark = _mat(WA.TEAM_COLORS.ALPHA.dark, 0.94)
	_glove_mat = _mat(Color("#23262b"), 0.94)
	_sleeve_mat = _mat(Color("#33372d"), 0.97)
	_hand_mat = StandardMaterial3D.new()
	_hand_mat.albedo_color = Color(0.44, 0.42, 0.38)
	_hand_mat.vertex_color_use_as_albedo = true
	_hand_mat.roughness = 0.87
	_hand_mat.metallic = 0.0

	for w in WA.WEAPONS:
		_build_gun(w)

	_build_flash()

	anim = AnimationPlayer.new()
	anim.name = "Anim"
	anim.root_node = NodePath("../Sway")
	add_child(anim)
	for w in WA.WEAPONS:
		var path := "res://assets/animations/%s_anims.tres" % w.id
		var lib: AnimationLibrary = load(path)
		if lib:
			anim.add_animation_library(w.id, lib)
	anim.animation_finished.connect(_on_anim_finished)
	set_weapon("pistol", false)


func _mat(c: Color, rough := 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = 0.0
	return m


func _no_shadow(mi: MeshInstance3D) -> void:
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = at
	mi.rotation = rot
	_no_shadow(mi)
	parent.add_child(mi)
	return mi


func _capsule(parent: Node3D, radius: float, height: float, at: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = radius
	cm.height = maxf(height, radius * 2.0 + 0.002)
	cm.radial_segments = 10
	cm.rings = 3
	cm.material = mat
	mi.mesh = cm
	mi.position = at
	mi.rotation = rot
	_no_shadow(mi)
	parent.add_child(mi)
	return mi


func _limb(parent: Node3D, a: Vector3, b: Vector3, thickness: float, mat: Material) -> MeshInstance3D:
	var dir := (b - a).normalized()
	var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var x := dir.cross(ref).normalized()
	var z := x.cross(dir).normalized()
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = thickness * 0.5
	cm.height = a.distance_to(b) + thickness
	cm.radial_segments = 10
	cm.rings = 3
	cm.material = mat
	mi.mesh = cm
	mi.transform = Transform3D(Basis(x, dir, z), (a + b) * 0.5)
	_no_shadow(mi)
	parent.add_child(mi)
	return mi

func _blob(parent: Node3D, radius: float, height: float, scl: Vector3, at: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = radius
	cm.height = maxf(height, radius * 2.0 + 0.002)
	cm.radial_segments = 14
	cm.rings = 4
	cm.material = mat
	mi.mesh = cm
	mi.position = at
	mi.rotation = rot
	mi.scale = scl
	_no_shadow(mi)
	parent.add_child(mi)
	return mi


func _tapered(parent: Node3D, a: Vector3, b: Vector3, ra: float, rb: float, mat: Material) -> MeshInstance3D:
	var dir := b - a
	var length := dir.length()
	if length < 0.0001:
		return null
	dir /= length
	var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var x := dir.cross(ref).normalized()
	var z := x.cross(dir).normalized()
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = rb
	cm.bottom_radius = ra
	cm.height = length
	cm.radial_segments = 14
	cm.rings = 2
	cm.material = mat
	mi.mesh = cm
	mi.transform = Transform3D(Basis(x, dir, z), (a + b) * 0.5)
	_no_shadow(mi)
	parent.add_child(mi)
	return mi


## Fabric sleeve from the glove gauntlet to the elbow, with a rolled cuff and a subtle team band.
func _sleeve(parent: Node3D, wrist: Vector3, elbow: Vector3) -> void:
	var v := elbow - wrist
	if v.length() < 0.02:
		return
	var dir := v.normalized()
	# slightly overlapping the glove gauntlet so no seam opens at the wrist
	var s0 := wrist - dir * 0.012
	_tapered(parent, s0 + dir * 0.018, s0 + dir * 0.050, 0.043, 0.045, _glove_mat)
	_tapered(parent, s0 + dir * 0.045, s0 + dir * 0.063, 0.0448, 0.0442, _sleeve_main)
	_tapered(parent, s0 + dir * 0.060, elbow, 0.0435, 0.058, _sleeve_mat)


## Riposte hand mesh in a baked pose. `anchor` is the grip point on the weapon in parent space,
## `off` the object anchor in hand space (lifted straight from Riposte's HAND_FRAMES).
func _riposte_hand(parent: Node3D, path: String, basis: Basis, off: Vector3, anchor: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "Hand"
	pivot.position = anchor - basis * off
	pivot.quaternion = basis.get_rotation_quaternion()
	parent.add_child(pivot)
	var scene: PackedScene = load(path)
	if scene:
		var mesh_root: Node = scene.instantiate()
		pivot.add_child(mesh_root)
		var nodes: Array = []
		if mesh_root is MeshInstance3D:
			nodes.append(mesh_root)
		for mi in mesh_root.find_children("*", "MeshInstance3D", true, false):
			nodes.append(mi)
		for mi in nodes:
			var m: MeshInstance3D = mi
			_no_shadow(m)
			for si in m.mesh.get_surface_count():
				m.set_surface_override_material(si, _hand_mat)
	return pivot


func _hand_wrist_world(pivot: Node3D) -> Vector3:
	# wrist centre in hand space (Riposte WRIST_OFF = 5.6 cm behind the palm)
	return pivot.position + pivot.basis * Vector3(0.0, 0.003, 0.056)


func _build_gun(w: Dictionary) -> void:
	var holder := Node3D.new()
	holder.name = "Gun_%s" % w.id
	holder.position = w.hip_pos
	holder.rotation = w.hip_rot
	mount_root.add_child(holder)
	holders[w.id] = holder

	var model := WA.build_model(w)
	holder.add_child(model)
	var mz: Node3D = model.get_node_or_null("Muzzle")
	if mz:
		muzzles[w.id] = mz

	# --- right hand: Riposte tactical glove on the grip ---
	var pistol: bool = w.id == "pistol"
	var r_basis: Basis = _hand_rp_basis if pistol else _hand_r_basis
	var r_off: Vector3 = Vector3(0.012, -0.028, -0.018) if pistol else Vector3(0.008, -0.030, -0.015)
	var r_path := "res://assets/models/riposte_ptrig_r.glb" if pistol else "res://assets/models/riposte_trigger_r.glb"
	var r_pivot := _riposte_hand(holder, r_path, r_basis, r_off, Vector3.ZERO)
	var r_elbow := Vector3(0.34, -0.42, 0.15)
	_sleeve(holder, _hand_wrist_world(r_pivot), r_elbow)

	# --- left arm: support hand (animated during reload) ---
	var anchor := Vector3(-0.006, -0.014, 0.002)
	var l_basis: Basis = _hand_lp_basis
	var l_off := Vector3(-0.004, -0.028, -0.028)
	var l_path := "res://assets/models/riposte_psup_l.glb"
	var l_elbow := Vector3(-0.33, -0.40, 0.13)
	match w.id:
		"ak47":
			anchor = Vector3(0.0, 0.128, -0.185)
			l_basis = _hand_l_basis
			l_off = Vector3(0.0, -0.048, -0.012)
			l_path = "res://assets/models/riposte_support_l.glb"
			l_elbow = Vector3(-0.34, -0.40, 0.14)
		"sniper":
			anchor = Vector3(0.0, 0.070, -0.225)
			l_basis = _hand_l_basis
			l_off = Vector3(0.0, -0.048, -0.012)
			l_path = "res://assets/models/riposte_support_l.glb"
			l_elbow = Vector3(-0.34, -0.40, 0.14)
	var left_support := Node3D.new()
	left_support.name = "LeftSupport"
	left_support.position = anchor
	holder.add_child(left_support)
	var left_hand := Node3D.new()
	left_hand.name = "LeftHand"
	left_support.add_child(left_hand)
	# LeftSupport sits on the grip anchor; the hand pivot is relative to it, and the sleeve
	# works in LeftSupport space so it follows the reload animation with the hand.
	var l_pivot := _riposte_hand(left_hand, l_path, l_basis, l_off, Vector3.ZERO)
	_sleeve(left_hand, _hand_wrist_world(l_pivot), l_elbow - anchor)

func _build_flash() -> void:
	flash_root = Node3D.new()
	flash_root.name = "MuzzleFlash"
	flash_root.visible = false
	mount_root.add_child(flash_root)
	var mat_y := StandardMaterial3D.new()
	mat_y.albedo_color = Color("#ffe07a")
	mat_y.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_y.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_y.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat_y.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat_y.no_depth_test = false
	var mat_o := mat_y.duplicate()
	mat_o.albedo_color = Color(1.0, 0.55, 0.18, 0.85)
	for i in 2:
		var q := MeshInstance3D.new()
		var pm := QuadMesh.new()
		pm.size = Vector2(0.26, 0.26)
		pm.material = mat_o if i == 0 else mat_y
		q.mesh = pm
		q.rotation.z = i * PI * 0.25
		q.rotation.y = i * PI * 0.5
		_no_shadow(q)
		flash_root.add_child(q)
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.030
	sm.height = 0.060
	sm.radial_segments = 8
	sm.rings = 4
	var core_mat := mat_y.duplicate()
	core_mat.albedo_color = Color("#fff3c4")
	sm.material = core_mat
	core.mesh = sm
	_no_shadow(core)
	flash_root.add_child(core)


func set_team(team: String) -> void:
	var tc: Dictionary = WA.TEAM_COLORS.get(team, WA.TEAM_COLORS.ALPHA)
	if _sleeve_main:
		_sleeve_main.albedo_color = tc.main.darkened(0.18)
	if _sleeve_dark:
		_sleeve_dark.albedo_color = tc.dark


func set_weapon(id: String, animate := true) -> void:
	weapon = id
	for k in holders:
		holders[k].visible = k == weapon
	ads_target = false
	ads_weight = 0.0
	ads_root.position = Vector3.ZERO
	ads_root.rotation = Vector3.ZERO
	ads_root.visible = true
	_flash_t = 0.0
	flash_root.visible = false
	_clip = "idle"
	_want_clip = "idle"
	_oneshot = "draw" if animate else ""
	anim.play("%s/%s" % [weapon, "draw" if animate else "idle"], 0.0)
	anim.speed_scale = 1.0


func ads_eased() -> float:
	return ads_weight * ads_weight * (3.0 - 2.0 * ads_weight)


func add_look(amount: Vector2) -> void:
	# amount is the look delta in radians from main._apply_look()
	_sway_target += Vector2(-amount.x, -amount.y) * 55.0
	_sway_target = _sway_target.clamp(Vector2(-5.0, -5.0), Vector2(5.0, 5.0))


func kick(strength: float) -> void:
	_recoil_vel += Vector3(randf_range(-0.22, 0.22) * strength, 0.62 * strength, 0.55 * strength)


func trigger_flash() -> void:
	if not muzzles.has(weapon):
		return
	var mz: Node3D = muzzles[weapon]
	flash_root.position = mount_root.to_local(mz.global_position)
	_flash_scale = 0.62 if weapon == "pistol" else (1.05 if weapon == "sniper" else 0.82)
	flash_root.scale = Vector3.ONE * _flash_scale
	flash_root.rotation.z = randf() * TAU
	flash_root.visible = true
	_flash_t = 0.055


func muzzle_position() -> Vector3:
	if muzzles.has(weapon):
		var mz: Node3D = muzzles[weapon]
		if is_instance_valid(mz):
			return mz.global_position
	return global_position


func is_reloading() -> bool:
	return _oneshot == "reload"


func play_fire() -> void:
	_oneshot = "fire"
	var full := "%s/fire" % weapon
	if anim.current_animation == full:
		anim.seek(0.0, true)
	else:
		anim.play(full, 0.03)


func play_reload() -> void:
	_oneshot = "reload"
	anim.play("%s/reload" % weapon, 0.10)


func play_draw() -> void:
	_oneshot = "draw"
	anim.play("%s/draw" % weapon, 0.0)


func _on_anim_finished(full: String) -> void:
	var clip := full
	var slash := full.find("/")
	if slash >= 0:
		clip = full.substr(slash + 1)
	if clip == _oneshot:
		_oneshot = ""
		_resume_locomotion()


func _resume_locomotion() -> void:
	var want := _want_clip
	_clip = want
	_oneshot = ""
	anim.speed_scale = 1.0
	anim.play("%s/%s" % [weapon, want], 0.16)


func update(delta: float, speed: float, grounded: bool) -> void:
	_speed = speed
	_grounded = grounded
	var w: Dictionary = WA.def(weapon)
	_weapon_index = WA.WEAPONS.find(w)

	# --- aim-down-sights blend ---
	var ads_rate := 7.0 if bool(w.scope) else 12.0
	ads_weight = move_toward(ads_weight, 1.0 if ads_target else 0.0, delta * ads_rate)
	var aw := ads_eased()
	var ads_pos: Vector3 = (w.ads_pos - w.hip_pos) * aw
	var ads_rot: Vector3 = (w.ads_rot - w.hip_rot) * aw
	ads_root.position = ads_pos
	ads_root.rotation = ads_rot
	# sniper: the rifle rises into the scope, then hides once the scope overlay has fully closed
	ads_root.visible = not (bool(w.scope) and ads_target and ads_weight > 0.92)

	# --- mouse sway ---
	_sway_target = _sway_target.lerp(Vector2.ZERO, clampf(delta * 9.0, 0.0, 1.0))
	_sway = _sway.lerp(_sway_target, clampf(delta * 14.0, 0.0, 1.0))
	var sway_k := 1.0 - 0.85 * aw
	sway_root.rotation = Vector3(deg_to_rad(_sway.y * 0.55 * sway_k), deg_to_rad(_sway.x * sway_k), deg_to_rad(_sway.x * 0.5 * sway_k))
	sway_root.position = Vector3(-_sway.x * 0.0009 * sway_k, _sway.y * 0.0009 * sway_k, 0.0)

	# --- spring recoil ---
	_recoil_vel += (-_recoil * 260.0 - _recoil_vel * 26.0) * delta
	_recoil += _recoil_vel * delta
	mount_root.rotation = Vector3(_recoil.y, _recoil.x, _recoil.x * 0.35)
	mount_root.position = Vector3(0.0, 0.0, _recoil.z)

	# --- muzzle flash timer ---
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			flash_root.visible = false

	# --- locomotion state while no one-shot clip is playing ---
	_want_clip = "idle"
	if grounded and speed > 5.9:
		_want_clip = "sprint"
	elif grounded and speed > 0.4:
		_want_clip = "walk"
	if _oneshot == "":
		if _want_clip != _clip or not anim.is_playing():
			_clip = _want_clip
			anim.play("%s/%s" % [weapon, _clip], 0.18)
		if _clip == "walk":
			anim.speed_scale = clampf(speed / 5.2, 0.75, 1.35)
		elif _clip == "sprint":
			anim.speed_scale = clampf(speed / 7.0, 0.85, 1.30)
		else:
			anim.speed_scale = 1.0
