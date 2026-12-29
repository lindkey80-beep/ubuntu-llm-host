extends Node3D
## Animated low-poly operator/bot model built from a CC0 Vuena GLB.
##
## Handles the team-coloured palette override, loop modes for the embedded
## clips (idle / walk / run / jump / fall / death) and a weapon attached to the
## right-hand bone.  While a weapon is held, a small analytic IK layer overrides
## the right arm so the character presents the gun forward instead of letting
## it dangle from the idle arm pose.

const WA = preload("res://scripts/weapon_assets.gd")

const LOOPING := ["idle", "walk", "run"]
const ONE_SHOT := ["jump", "fall", "death"]
const STATE_BLEND := 0.18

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

# Cached bone indices + arm segment lengths for the carry IK.
var _i_hips := -1
var _i_arm := -1
var _i_fore := -1
var _i_hand := -1
var _l1 := 0.221
var _l2 := 0.139

# Right arm target in Hips space (grip space): wrist position, hand forward
# direction and elbow pole, all relative to the character's facing (+Z forward).
const CARRY_WRIST := Vector3(-0.20, 0.36, 0.195)
const CARRY_HAND_DIR := Vector3(0.16, 0.08, 1.0)
const CARRY_POLE := Vector3(-0.55, -0.65, -0.45)
const CARRY_BARREL := Vector3(0.11, 0.02, 1.0)
const GRIP_IN_PALM := 0.05


func setup(model_kind: String, model_team: String) -> void:
	kind = model_kind
	team = model_team
	process_priority = 100
	model = load("res://assets/models/%s.glb" % kind).instantiate()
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
		_i_hips = skeleton.find_bone("mixamorig_Hips")
		_i_arm = skeleton.find_bone("mixamorig_RightArm")
		_i_fore = skeleton.find_bone("mixamorig_RightForeArm")
		_i_hand = skeleton.find_bone("mixamorig_RightHand")
		if _i_fore >= 0 and _i_arm >= 0:
			_l1 = skeleton.get_bone_rest(_i_fore).origin.length()
		if _i_hand >= 0 and _i_fore >= 0:
			_l2 = skeleton.get_bone_rest(_i_hand).origin.length()
	if anim:
		for clip in LOOPING:
			if anim.has_animation(clip):
				anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
		for clip in ONE_SHOT:
			if anim.has_animation(clip):
				anim.get_animation(clip).loop_mode = Animation.LOOP_NONE
		if anim.has_animation("idle"):
			anim.play("idle")
			_state = "idle"
	apply_team()


func apply_team() -> void:
	if _base_mat == null or body == null:
		return
	var path := "res://assets/textures/characters/%s_%s.png" % [kind, team.to_lower()]
	if not ResourceLoader.exists(path):
		return
	var tex: Texture2D = load(path)
	var mat: StandardMaterial3D = _base_mat.duplicate()
	mat.albedo_texture = tex
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	# The source palette doubles as an emissive map; on the team palette that
	# would keep glowing the original cyan/orange cells, so switch it off and
	# let the arena lighting shade the flat colours naturally.
	mat.emission_enabled = false
	mat.roughness = 0.82
	mat.metallic = 0.0
	# The arena sun is very bright; scale the flat palette down so team colours
	# and the robot's whites are not blown out.
	mat.albedo_color = Color(0.56, 0.56, 0.57)
	body.set_surface_override_material(0, mat)


func set_team(t: String) -> void:
	team = t
	apply_team()


func set_state(state: String) -> void:
	if anim == null or state == _state:
		return
	if _dead and state != "death":
		return
	if not anim.has_animation(state):
		return
	_state = state
	anim.play(state, STATE_BLEND)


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
	if anim == null:
		return
	_dead = true
	_state = "death"
	anim.play("death", 0.08)


func revive() -> void:
	_dead = false
	_state = ""
	if anim and anim.has_animation("idle"):
		anim.play("idle", 0.1)
		_state = "idle"


## Attaches (or swaps) a weapon model into the right hand.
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
	var holder := WA.build_model(w, 0.78 if kind == "bot" else -1.0)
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


func _basis_from_y(y_axis: Vector3, ref: Vector3) -> Basis:
	var y := y_axis.normalized()
	var r := ref
	if absf(y.dot(r)) > 0.95:
		r = Vector3(0.0, 0.0, 1.0)
	var x := y.cross(r).normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z)


## Analytic two-bone IK for the right arm so the character presents the weapon
## forward.  The hand's global basis is driven directly, and the weapon mount
## offset is derived from the desired barrel direction in skeleton space.
func _update_carry_pose() -> void:
	var hips := skeleton.get_bone_global_pose(_i_hips)
	var s_global := skeleton.get_bone_global_pose(_i_arm)
	var shoulder := s_global.origin

	# target wrist and grip in skeleton space
	var wrist_t := hips.origin + CARRY_WRIST
	var hand_dir := CARRY_HAND_DIR.normalized()
	var hand_basis := _basis_from_y(hand_dir, Vector3.UP)
	var grip_pos := wrist_t + hand_dir * GRIP_IN_PALM

	# clamp reach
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

	# upper arm
	var upper_y := (elbow - shoulder).normalized()
	var upper_b := _basis_from_y(upper_y, Vector3.BACK)
	skeleton.set_bone_global_pose(_i_arm, Transform3D(upper_b, shoulder))
	# forearm (origin follows the upper arm; recompute for accuracy)
	var fore_origin := skeleton.get_bone_global_pose(_i_fore).origin
	var fore_y := (wrist_t - fore_origin).normalized()
	var fore_b := _basis_from_y(fore_y, Vector3.BACK)
	skeleton.set_bone_global_pose(_i_fore, Transform3D(fore_b, fore_origin))
	# hand
	skeleton.set_bone_global_pose(_i_hand, Transform3D(hand_basis, wrist_t))

	# weapon holder transform in skeleton space: barrel along +Z, up +Y
	var barrel := CARRY_BARREL.normalized()
	var gz := -barrel
	var gy := Vector3.UP
	var gx := gy.cross(gz).normalized()
	gz = gx.cross(gy).normalized()
	var gun_basis := Basis(gx, gy, gz)

	var inv_h := hand_basis.transposed()
	_weapon_rig.transform = Transform3D(inv_h * gun_basis, inv_h * (grip_pos - wrist_t))
