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
var _skin_mat: StandardMaterial3D
var _flash_scale := 1.0
var _weapon_index := 0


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

	_sleeve_main = _mat(WA.TEAM_COLORS.ALPHA.main, 0.88)
	_sleeve_dark = _mat(WA.TEAM_COLORS.ALPHA.dark, 0.92)
	_skin_mat = _mat(WA.SKIN.darkened(0.05), 0.86)
	_sleeve_main.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_sleeve_dark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_skin_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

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


func _limb(parent: Node3D, a: Vector3, b: Vector3, thick: float, mat: Material) -> MeshInstance3D:
	var dir := (b - a).normalized()
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.96 else Vector3.RIGHT
	var length := a.distance_to(b)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(thick, thick, length)
	bm.material = mat
	mi.mesh = bm
	mi.transform = Transform3D(Basis.looking_at(dir, up), (a + b) * 0.5)
	_no_shadow(mi)
	parent.add_child(mi)
	return mi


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

	# --- right arm: compact blocky hand on the grip, forearm diving off-screen ---
	_box(holder, Vector3(0.050, 0.068, 0.084), Vector3(0.006, -0.020, 0.012), _skin_mat, Vector3(0.10, 0.0, 0.12))
	_box(holder, Vector3(0.028, 0.052, 0.048), Vector3(-0.022, -0.008, -0.002), _skin_mat, Vector3(0.05, 0.0, 0.22))
	var wrist := Vector3(0.024, -0.050, 0.048)
	var elbow := Vector3(0.245, -0.500, 0.360)
	_limb(holder, wrist, elbow, 0.062, _sleeve_dark)
	var cuff_pos := wrist.lerp(elbow, 0.13)
	var cuff := _box(holder, Vector3(0.072, 0.072, 0.046), cuff_pos, _sleeve_main)
	cuff.transform = Transform3D(Basis.looking_at((elbow - wrist).normalized(), Vector3.UP), cuff_pos)

	# --- left arm: blocky hand on the support point, animated during reload ---
	var support := Vector3(-0.034, -0.040, 0.018)
	var left_hand_size := Vector3(0.044, 0.060, 0.068)
	var left_elbow := Vector3(-0.240, -0.460, 0.300)
	match w.id:
		"ak47":
			support = Vector3(0.0, 0.060, -0.175)
			left_hand_size = Vector3(0.056, 0.050, 0.104)
			left_elbow = Vector3(-0.270, -0.500, 0.360)
		"sniper":
			support = Vector3(0.0, 0.004, -0.185)
			left_hand_size = Vector3(0.056, 0.050, 0.110)
			left_elbow = Vector3(-0.260, -0.500, 0.340)
	var left_support := Node3D.new()
	left_support.name = "LeftSupport"
	left_support.position = support
	holder.add_child(left_support)
	var left_hand := Node3D.new()
	left_hand.name = "LeftHand"
	left_support.add_child(left_hand)
	_box(left_hand, left_hand_size, Vector3(0.0, -0.018, 0.004), _skin_mat, Vector3(0.05, 0.0, 0.10 if w.id != "pistol" else 0.30))
	var lwrist := Vector3(0.0, -0.030, 0.032)
	var lelbow := left_elbow - support
	_limb(left_hand, lwrist, lelbow, 0.060, _sleeve_dark)
	var lcuff_pos := lwrist.lerp(lelbow, 0.12)
	var lcuff := _box(left_hand, Vector3(0.070, 0.070, 0.044), lcuff_pos, _sleeve_main)
	lcuff.transform = Transform3D(Basis.looking_at((lelbow - lwrist).normalized(), Vector3.UP), lcuff_pos)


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
		_sleeve_main.albedo_color = tc.main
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
	var ads_rate := 11.0
	ads_weight = move_toward(ads_weight, 1.0 if ads_target else 0.0, delta * ads_rate)
	var aw := ads_weight * ads_weight * (3.0 - 2.0 * ads_weight)
	var ads_pos: Vector3 = (w.ads_pos - w.hip_pos) * aw
	var ads_rot: Vector3 = (w.ads_rot - w.hip_rot) * aw
	ads_root.position = ads_pos
	ads_root.rotation = ads_rot
	# sniper scope replaces the viewmodel with the HUD scope overlay
	ads_root.visible = not (ads_target and bool(w.scope))

	# --- mouse sway ---
	_sway_target = _sway_target.lerp(Vector2.ZERO, clampf(delta * 9.0, 0.0, 1.0))
	_sway = _sway.lerp(_sway_target, clampf(delta * 14.0, 0.0, 1.0))
	sway_root.rotation = Vector3(deg_to_rad(_sway.y * 0.55), deg_to_rad(_sway.x), deg_to_rad(_sway.x * 0.5))
	sway_root.position = Vector3(-_sway.x * 0.0009, _sway.y * 0.0009, 0.0)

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
