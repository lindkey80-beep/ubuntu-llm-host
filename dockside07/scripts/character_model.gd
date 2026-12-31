extends Node3D
## Animated low-poly soldier built from PolyMolly's "soldier" character
## (Poly Molly Free License v1.2, https://polymolly.dev), baked into
## res://assets/models/soldier_poly.res by tools/build_poly_soldier.gd.
##
## Handles the per-team uniform palette + chest patch, 8-way directional
## locomotion (forward / strafes / backpedal / diagonals) with playback speed
## matched to ground speed, the jump / air / land state machine, the death
## clip and a weapon attached to the right-hand bone. While a weapon is held
## a two-bone IK layer poses the right arm so the soldier presents the gun
## forward in character space (independent of lower-body strafe yaw).

const WA = preload("res://scripts/weapon_assets.gd")

const MODEL_PATH := "res://assets/models/soldier_poly.res"
const STATE_BLEND := 0.16
const DIRS := ["fwd", "fwd_l", "left", "back_l", "back", "back_r", "right", "fwd_r"]
# Speed gates and fallback natural ground speeds (m/s, also baked into the
# clip metadata as "speed_mps"). Playback speed = move_speed / natural_speed,
# so the planted foot stays put on the ground instead of sliding.
const TIERS := [
	{"name": "walk", "max_speed": 2.2, "default_mps": 1.44},
	{"name": "run", "max_speed": 3.75, "default_mps": 3.2},
	{"name": "jog", "max_speed": 5.3, "default_mps": 4.28},
	{"name": "sprint", "max_speed": 999.0, "default_mps": 6.71},
]
const IDLE_SPEED := 0.35
const JUMP_START_SPEED := 1.2
const JUMP_START_OFFSET := 0.12
const JUMP_AIR_OFFSET := 0.15
const LAND_SPEED := 1.35
const LAND_LOCK := 0.34
const DEATH_SPEED := 1.25

# Palette atlas layout: 32 swatches across; these columns are the olive
# jacket / trousers / sleeves / helmet and take the team colour ramp. The tan
# plate carrier (7-10), boots, gloves, skin, hair and eyes stay untouched.
const PALETTE_COLS := 32
const TEAM_SWATCHES := [0, 1, 2, 3, 4, 5, 6, 14, 15, 16, 17, 23, 24, 25]
const TEAM_TARGET := {
	"ALPHA": Color(0.84, 0.38, 0.14),
	"BRAVO": Color(0.10, 0.60, 0.62),
}

var kind := "player"
var team := "ALPHA"
var model: Node3D
var skeleton: Skeleton3D
var anim: AnimationPlayer
var body: MeshInstance3D
var _base_mat: StandardMaterial3D
var _palette_img: Image
var _state := ""
var _dead := false
var _cur_clip := ""
var _hand: BoneAttachment3D
var _weapon_id := ""
var _weapon_rig: Node3D
var _muzzle: Node3D
var _patch: MeshInstance3D
var _patch_mat: StandardMaterial3D
var _natural := {}

var _was_grounded := true
var _air_t := 0.0
var _land_t := 0.0

var _i_hips := -1
var _i_arm := -1
var _i_fore := -1
var _i_hand := -1
var _l1 := 0.259
var _l2 := 0.188
var _rest_dir_arm := Vector3(-1, 0, 0)
var _rest_dir_fore := Vector3(-1, 0, 0)
var _rest_dir_hand := Vector3(-1, 0, 0)

# Right arm target in character space (soldier faces +Z forward, left = +X).
const CARRY_WRIST := Vector3(-0.16, 0.19, 0.24)
const CARRY_HAND_DIR := Vector3(0.12, 0.08, 1.0)
const CARRY_POLE := Vector3(-0.55, -0.65, -0.45)
const CARRY_BARREL := Vector3(0.10, 0.02, 1.0)
const GRIP_IN_PALM := 0.055


func setup(model_kind: String, model_team: String) -> void:
	kind = model_kind
	team = model_team
	process_priority = 100
	var scene: PackedScene = load(MODEL_PATH)
	if scene == null:
		push_error("missing soldier model " + MODEL_PATH)
		return
	model = scene.instantiate()
	add_child(model)
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		skeleton = skels[0]
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	if not meshes.is_empty():
		body = meshes[0]
		if body.mesh:
			var m = body.mesh.surface_get_material(0)
			if m is StandardMaterial3D:
				_base_mat = m
				if _base_mat.albedo_texture:
					_palette_img = _base_mat.albedo_texture.get_image()
					if _palette_img != null:
						if _palette_img.is_compressed():
							_palette_img.decompress()
						_palette_img.convert(Image.FORMAT_RGBA8)
	var aps := model.find_children("*", "AnimationPlayer", true, false)
	if not aps.is_empty():
		anim = aps[0]
	if model.has_meta("natural_speeds"):
		var ns = model.get_meta("natural_speeds")
		if ns is Dictionary:
			_natural = ns
	if skeleton:
		_i_hips = skeleton.find_bone("mixamorig_Hips")
		_i_arm = skeleton.find_bone("mixamorig_RightArm")
		_i_fore = skeleton.find_bone("mixamorig_RightForeArm")
		_i_hand = skeleton.find_bone("mixamorig_RightHand")
		if _i_fore >= 0 and _i_arm >= 0:
			_rest_dir_arm = skeleton.get_bone_rest(_i_fore).origin
			_l1 = maxf(_rest_dir_arm.length(), 0.001)
			_rest_dir_arm = _rest_dir_arm.normalized()
		if _i_hand >= 0 and _i_fore >= 0:
			_rest_dir_fore = skeleton.get_bone_rest(_i_hand).origin
			_l2 = maxf(_rest_dir_fore.length(), 0.001)
			_rest_dir_fore = _rest_dir_fore.normalized()
		_build_patch()
	if anim:
		if anim.has_animation("idle"):
			anim.play("idle")
			_state = "idle"
			_cur_clip = "idle"
	apply_team()


func _build_patch() -> void:
	var i_chest := skeleton.find_bone("mixamorig_Spine2")
	if i_chest < 0:
		return
	var mount := BoneAttachment3D.new()
	mount.name = "PatchMount"
	mount.bone_name = "mixamorig_Spine2"
	skeleton.add_child(mount)
	_patch = MeshInstance3D.new()
	_patch.name = "TeamPatch"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.16, 0.10, 0.02)
	_patch.mesh = bm
	_patch.position = Vector3(0.0, 0.072, 0.180)
	_patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_patch_mat = StandardMaterial3D.new()
	_patch_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.material = _patch_mat
	mount.add_child(_patch)


func _recolor_palette(src: Image, target: Color) -> Image:
	var img: Image = src.duplicate()
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return img
	var sw := w / PALETTE_COLS
	if sw <= 0:
		return img
	for idx in TEAM_SWATCHES:
		var swatch: int = int(idx)
		var col: int = swatch * sw + sw / 2
		var base: Color = img.get_pixel(col, h / 2)
		var k: float = base.get_luminance() / 0.36
		var c: Color = Color(target.r * k, target.g * k, target.b * k, base.a).clamp()
		for x in range(swatch * sw, (swatch + 1) * sw):
			for y in h:
				img.set_pixel(x, y, c)
	return img


func _apply_team_to_material(mat: StandardMaterial3D) -> void:
	if _palette_img != null:
		var target: Color = TEAM_TARGET.get(team, TEAM_TARGET.ALPHA)
		var img := _recolor_palette(_palette_img, target)
		mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.albedo_color = Color.WHITE
	mat.roughness = 0.9


func apply_team() -> void:
	var tc: Dictionary = WA.TEAM_COLORS.get(team, WA.TEAM_COLORS.ALPHA)
	if _base_mat != null and body != null:
		var mat: StandardMaterial3D = _base_mat.duplicate()
		mat.resource_name = "PolySoldierMat_" + team
		_apply_team_to_material(mat)
		body.set_surface_override_material(0, mat)
	if _patch_mat:
		_patch_mat.albedo_color = tc.main
		_patch_mat.emission_enabled = true
		_patch_mat.emission = tc.main
		_patch_mat.emission_energy_multiplier = 0.35


func set_team(t: String) -> void:
	team = t
	apply_team()


func _tier_for_speed(speed: float) -> Dictionary:
	for t in TIERS:
		if speed < float(t.max_speed):
			return t
	return TIERS[TIERS.size() - 1]


func _dir_for_move(local_move: Vector3) -> int:
	if local_move.length_squared() < 1e-5:
		return 0
	var deg := rad_to_deg(atan2(local_move.x, local_move.z))
	return wrapi(int(round(deg / 45.0)), 0, 8)


func _play_idle() -> void:
	if _state == "idle":
		return
	_state = "idle"
	_cur_clip = "idle"
	if anim and anim.has_animation("idle"):
		anim.speed_scale = 1.0
		anim.play("idle", STATE_BLEND)


func _play_loco(clip: String, play_speed: float) -> void:
	if _state == "loco" and _cur_clip == clip:
		anim.speed_scale = play_speed
		return
	var phase := 0.0
	if _state == "loco" and anim.current_animation_length > 0.001:
		phase = fposmod(anim.current_animation_position / anim.current_animation_length, 1.0)
	_state = "loco"
	_cur_clip = clip
	anim.speed_scale = play_speed
	if anim.has_animation(clip):
		anim.play(clip, STATE_BLEND)
		if phase > 0.001:
			anim.seek(phase * anim.get_animation(clip).length, true)


func _play_air(clip: String, play_speed: float, start_at: float) -> void:
	if _state == clip and _cur_clip == clip:
		anim.speed_scale = play_speed
		return
	_state = clip
	_cur_clip = clip
	if anim and anim.has_animation(clip):
		anim.speed_scale = play_speed
		anim.play(clip, 0.10)
		anim.seek(minf(start_at, anim.get_animation(clip).length), true)


func _play_landing() -> void:
	_state = "jump_land"
	_cur_clip = "jump_land"
	_land_t = LAND_LOCK
	if anim and anim.has_animation("jump_land"):
		anim.speed_scale = LAND_SPEED
		anim.play("jump_land", 0.06)
		anim.seek(0.0, true)


## Call every frame. `local_move` is the horizontal movement direction/velocity
## in character space (x = left, z = forward, magnitude = ground speed).
## Selects the 8-way gait clip for `speed` and scales its playback so the
## planted foot stays in sync with the ground, or runs the jump / landing
## animation state machine while airborne / recovering.
func update_locomotion(speed: float, grounded: bool, vy: float, local_move := Vector3.ZERO) -> void:
	if _dead or anim == null:
		return
	if not grounded:
		if _was_grounded:
			_was_grounded = false
			_air_t = 0.0
			_land_t = 0.0
		if vy > 0.5:
			_play_air("jump_start", JUMP_START_SPEED, JUMP_START_OFFSET)
		else:
			_play_air("jump_air", 1.0, JUMP_AIR_OFFSET)
		return
	if not _was_grounded:
		_was_grounded = true
		if _air_t > 0.04:
			_play_landing()
	if _land_t > 0.0:
		return
	if speed <= IDLE_SPEED:
		_play_idle()
		return
	var tier_def := _tier_for_speed(speed)
	var tier: String = str(tier_def.name)
	var nat: float = float(_natural.get(tier, tier_def.default_mps))
	var play_speed := clampf(speed / maxf(nat, 0.1), 0.35, 1.8)
	var dir := _dir_for_move(local_move)
	var clip := "%s_%s" % [tier, DIRS[dir]]
	_play_loco(clip, play_speed)


func play_death() -> void:
	if _dead:
		return
	_dead = true
	_state = "dead"
	_cur_clip = "death"
	_land_t = 0.0
	if anim and anim.has_animation("death"):
		anim.speed_scale = DEATH_SPEED
		anim.play("death", 0.10)


func revive() -> void:
	_dead = false
	_state = ""
	_cur_clip = ""
	_land_t = 0.0
	_air_t = 0.0
	_was_grounded = true
	if anim:
		anim.speed_scale = 1.0
		if anim.has_animation("idle"):
			anim.play("idle", 0.1)
			_state = "idle"
			_cur_clip = "idle"


func attach_weapon(id: String) -> void:
	if skeleton == null:
		return
	if _weapon_id == id and _weapon_rig != null:
		return
	clear_weapon()
	_weapon_id = id
	if _hand == null:
		_hand = BoneAttachment3D.new()
		_hand.name = "HandMount"
		_hand.bone_name = "mixamorig_RightHand"
		skeleton.add_child(_hand)
	var w := WA.def(id)
	_weapon_rig = Node3D.new()
	_weapon_rig.name = "WeaponRig"
	_hand.add_child(_weapon_rig)
	var holder := WA.build_model(w, 0.82 if kind == "bot" else -1.0)
	_weapon_rig.add_child(holder)
	_muzzle = holder.get_node_or_null("Muzzle")


func clear_weapon() -> void:
	if _weapon_rig != null:
		_weapon_rig.queue_free()
		_weapon_rig = null
		_muzzle = null
		_weapon_id = ""


func muzzle_node() -> Node3D:
	if _muzzle != null and is_instance_valid(_muzzle):
		return _muzzle
	return null


func muzzle_global() -> Vector3:
	if _muzzle != null and is_instance_valid(_muzzle):
		return _muzzle.global_position
	return global_position + Vector3(0.0, 0.2, 0.0)


func _process(delta: float) -> void:
	if _land_t > 0.0:
		_land_t = maxf(_land_t - delta, 0.0)
	if not _was_grounded:
		_air_t += delta
	if _dead or _weapon_rig == null or skeleton == null or _i_arm < 0 or _i_hips < 0:
		return
	_update_carry_pose()


func _update_carry_pose() -> void:
	var hips := skeleton.get_bone_global_pose(_i_hips)
	var shoulder := skeleton.get_bone_global_pose(_i_arm).origin
	var wrist_t := hips.origin + CARRY_WRIST
	var hand_dir := CARRY_HAND_DIR.normalized()
	var grip_pos := wrist_t + hand_dir * GRIP_IN_PALM

	var reach := wrist_t - shoulder
	var dist := reach.length()
	var max_reach := _l1 + _l2 - 0.002
	if dist > max_reach:
		reach = reach / dist * max_reach
		dist = max_reach
		wrist_t = shoulder + reach
		grip_pos = wrist_t + hand_dir * GRIP_IN_PALM
	var dir := reach / maxf(dist, 0.0001)
	var cos_a := clampf((_l1 * _l1 + dist * dist - _l2 * _l2) / (2.0 * _l1 * dist), -1.0, 1.0)
	var a := _l1 * cos_a
	var h := sqrt(maxf(_l1 * _l1 - a * a, 0.0))
	var pole := CARRY_POLE - dir * CARRY_POLE.dot(dir)
	if pole.length() < 0.0001:
		pole = Vector3(0.0, -1.0, 0.0)
	pole = pole.normalized()
	var elbow := shoulder + dir * a + pole * h

	var upper_y := (elbow - shoulder).normalized()
	skeleton.set_bone_global_pose(_i_arm, Transform3D(Basis(Quaternion(_rest_dir_arm, upper_y)), shoulder))
	var fore_origin := skeleton.get_bone_global_pose(_i_fore).origin
	var fore_y := (wrist_t - fore_origin).normalized()
	skeleton.set_bone_global_pose(_i_fore, Transform3D(Basis(Quaternion(_rest_dir_fore, fore_y)), fore_origin))
	var hand_basis := Basis(Quaternion(_rest_dir_hand, hand_dir))
	skeleton.set_bone_global_pose(_i_hand, Transform3D(hand_basis, wrist_t))

	var barrel := CARRY_BARREL.normalized()
	var gz := -barrel
	var gy := Vector3.UP
	var gx := gy.cross(gz).normalized()
	gz = gx.cross(gy).normalized()
	var gun_basis := Basis(gx, gy, gz)

	var inv_h := hand_basis.transposed()
	_weapon_rig.transform = Transform3D(inv_h * gun_basis, inv_h * (grip_pos - wrist_t))
