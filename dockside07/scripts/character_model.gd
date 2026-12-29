extends Node3D
## Animated realistic soldier model built from the CC0 Mint "Low-poly Soldier".
##
## Handles the team tint + chest patch, the embedded clips
## (idle-a / walk / jog / jump-2), death tip-over and a weapon attached to the
## right-hand bone.  While a weapon is held, a two-bone IK layer poses the
## right arm so the soldier presents the gun forward.

const WA = preload("res://scripts/weapon_assets.gd")

const STATE_MAP := {
	"idle": "idle-a", "walk": "walk", "run": "jog",
	"jump": "jump-2", "fall": "jump-2", "dead": "idle-a",
}
const LOOPING := ["idle-a", "walk", "jog"]
const STATE_BLEND := 0.16

var kind := "player"
var team := "ALPHA"
var model: Node3D
var skeleton: Skeleton3D
var anim: AnimationPlayer
var body: MeshInstance3D
var _base_mat: StandardMaterial3D
var _state := ""
var _dead := false
var _hand: BoneAttachment3D
var _weapon_id := ""
var _weapon_rig: Node3D
var _muzzle: Node3D
var _patch: MeshInstance3D
var _patch_mat: StandardMaterial3D
var _death_tween: Tween

var _i_hips := -1
var _i_arm := -1
var _i_fore := -1
var _i_hand := -1
var _l1 := 0.28
var _l2 := 0.15
var _rest_dir_arm := Vector3(0, -1, 0)
var _rest_dir_fore := Vector3(0, -1, 0)

# Right arm target in Hips space (soldier faces +Z forward).
const CARRY_WRIST := Vector3(-0.16, 0.19, 0.24)
const CARRY_HAND_DIR := Vector3(0.12, 0.08, 1.0)
const CARRY_POLE := Vector3(-0.55, -0.65, -0.45)
const CARRY_BARREL := Vector3(0.10, 0.02, 1.0)
const GRIP_IN_PALM := 0.055


func setup(model_kind: String, model_team: String) -> void:
	kind = model_kind
	team = model_team
	process_priority = 100
	model = load("res://assets/models/soldier.glb").instantiate()
	add_child(model)
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		skeleton = skels[0]
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		body = mi
		if body.mesh:
			for s in body.mesh.get_surface_count():
				var m = body.mesh.surface_get_material(s)
				if m is StandardMaterial3D:
					_base_mat = m
					break
	for ap in model.find_children("*", "AnimationPlayer", true, false):
		anim = ap
	if skeleton:
		_i_hips = skeleton.find_bone("Hips")
		_i_arm = skeleton.find_bone("RightUpperArm")
		_i_fore = skeleton.find_bone("RightLowerArm")
		_i_hand = skeleton.find_bone("RightHand")
		if _i_fore >= 0 and _i_arm >= 0:
			_rest_dir_arm = skeleton.get_bone_rest(_i_fore).origin
			_l1 = _rest_dir_arm.length()
			_rest_dir_arm = _rest_dir_arm.normalized()
		if _i_hand >= 0 and _i_fore >= 0:
			_rest_dir_fore = skeleton.get_bone_rest(_i_hand).origin
			_l2 = _rest_dir_fore.length()
			_rest_dir_fore = _rest_dir_fore.normalized()
		_build_patch()
	if anim:
		for clip in LOOPING:
			if anim.has_animation(clip):
				anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
		if anim.has_animation("jump-2"):
			anim.get_animation("jump-2").loop_mode = Animation.LOOP_NONE
		if anim.has_animation("idle-a"):
			anim.play("idle-a")
			_state = "idle"
	apply_team()


func _build_patch() -> void:
	if skeleton == null:
		return
	var i_chest := skeleton.find_bone("Chest")
	if i_chest < 0:
		return
	var mount := BoneAttachment3D.new()
	mount.name = "PatchMount"
	mount.bone_name = "Chest"
	skeleton.add_child(mount)
	_patch = MeshInstance3D.new()
	_patch.name = "TeamPatch"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.15, 0.10, 0.022)
	_patch.mesh = bm
	_patch.position = Vector3(0.0, 0.045, 0.155)
	_patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_patch_mat = StandardMaterial3D.new()
	_patch_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.material = _patch_mat
	mount.add_child(_patch)


func apply_team() -> void:
	var tc: Dictionary = WA.TEAM_COLORS.get(team, WA.TEAM_COLORS.ALPHA)
	if _base_mat != null and body != null:
		var mat: StandardMaterial3D = _base_mat.duplicate()
		# warm / cool tint to distinguish the two teams on the camo uniform
		mat.albedo_color = Color(1.0, 0.87, 0.78) if team == "ALPHA" else Color(0.76, 0.94, 1.0)
		mat.roughness = 0.9
		body.set_surface_override_material(0, mat)
	if _patch_mat:
		_patch_mat.albedo_color = tc.main
		_patch_mat.emission_enabled = true
		_patch_mat.emission = tc.main
		_patch_mat.emission_energy_multiplier = 0.35


func set_team(t: String) -> void:
	team = t
	apply_team()


func set_state(state: String) -> void:
	if anim == null or state == _state:
		return
	if _dead and state != "dead":
		return
	var clip: String = STATE_MAP.get(state, state)
	if not anim.has_animation(clip):
		return
	_state = state
	if state == "jump" or state == "fall":
		# one-shot hop pose; hold the last frame while airborne
		anim.play(clip, STATE_BLEND)
		anim.seek(0.25, true)
	else:
		anim.play(clip, STATE_BLEND)


func update_locomotion(speed: float, grounded: bool, vy: float) -> void:
	if _dead:
		return
	if not grounded:
		set_state("jump" if vy > 0.6 else "fall")
	elif speed > 4.4:
		set_state("run")
	elif speed > 0.35:
		set_state("walk")
	else:
		set_state("idle")


func play_death() -> void:
	_dead = true
	_state = "dead"
	if anim:
		anim.stop()
	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	_death_tween = create_tween().set_parallel(true)
	_death_tween.tween_property(model, "rotation:x", -PI * 0.5, 0.42).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_death_tween.tween_property(model, "position:y", 0.12, 0.42)


func revive() -> void:
	_dead = false
	_state = ""
	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	model.rotation.x = 0.0
	model.position = Vector3.ZERO
	if anim and anim.has_animation("idle-a"):
		anim.play("idle-a", 0.1)
		_state = "idle"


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
		_hand.bone_name = "RightHand"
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


func _process(_delta: float) -> void:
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
	var hand_basis := Basis(Quaternion(Vector3(0.0, -1.0, 0.0), hand_dir))
	skeleton.set_bone_global_pose(_i_hand, Transform3D(hand_basis, wrist_t))

	var barrel := CARRY_BARREL.normalized()
	var gz := -barrel
	var gy := Vector3.UP
	var gx := gy.cross(gz).normalized()
	gz = gx.cross(gy).normalized()
	var gun_basis := Basis(gx, gy, gz)

	var inv_h := hand_basis.transposed()
	_weapon_rig.transform = Transform3D(inv_h * gun_basis, inv_h * (grip_pos - wrist_t))
