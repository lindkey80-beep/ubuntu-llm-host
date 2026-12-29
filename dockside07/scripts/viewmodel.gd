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
##   │           │   ├─ HandRig (articulated gloved right hand + fingers/thumb)
##   │           │   └─ LeftSupport/LeftHand/HandRig (articulated support hand)
##   │           └─ MuzzleFlash
##   ├─ ArmR / ArmL (two-bone IK sleeves per weapon, under Sway)
##   ├─ Movement Anim (pistol/ak47/sniper libraries)
##   └─ ScopeLayer (full-screen optical scope overlay)
##
## Hand poses, finger curls, grip frames and arm placement follow the procedural
## hand rig in Riposte: Frontline (MIT, BenDBSS); see assets/models/LICENSE-RIPOSTE-MIT.txt.

const WA = preload("res://scripts/weapon_assets.gd")

const SCOPE_SHADER := """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform float strength : hint_range(0.0, 1.0) = 0.0;
uniform float lens_radius = 0.445;
uniform float kick = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	float min_dim = min(res.x, res.y);
	vec2 p = (SCREEN_UV - vec2(0.5)) * res / min_dim;
	float r = length(p);
	float t = clamp(strength, 0.0, 1.0);
	// iris closes from off-screen down to the ocular radius
	float hole = mix(1.55, lens_radius, t);
	float edge = 0.0025 + 0.002 * (1.0 - t);
	float inside = 1.0 - smoothstep(hole - edge, hole + edge, r);

	// eye-relief breathing drift + recoil kick (world moves under the fixed reticle)
	float bt = TIME;
	vec2 drift = vec2(sin(bt * 1.25) * 0.0016 + sin(bt * 2.73) * 0.0006,
			sin(bt * 2.95) * 0.0011 + sin(bt * 1.71) * 0.0005) * (0.25 + 0.75 * t);
	drift += vec2(0.0065, 0.010) * kick * t;
	float rot = kick * 0.012 * t;
	float cs = cos(rot), sn = sin(rot);
	vec2 q = vec2(p.x * cs - p.y * sn, p.x * sn + p.y * cs) - drift;

	float rr = length(q) / max(hole, 0.001);
	// slight optical barrel distortion toward the edge of the ocular
	float dist = 1.0 + 0.022 * t * (rr * rr - 0.35);
	vec2 qd = q * dist;
	vec2 uv = vec2(0.5) + qd * min_dim * SCREEN_PIXEL_SIZE;

	// radial chromatic aberration grows toward the lens edge
	vec2 dir = normalize(q + vec2(1e-5));
	float ca_px = (0.55 + 2.4 * rr * rr) * t;
	vec2 offs = dir * SCREEN_PIXEL_SIZE;
	vec3 col;
	col.r = texture(screen_tex, uv + offs * ca_px).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - offs * ca_px).b;

	// edge softness (spherical aberration) blended in near the rim
	float blur_px = smoothstep(0.62, 1.0, rr) * t * 3.2;
	if (blur_px > 0.05) {
		vec3 soft = texture(screen_tex, uv + offs * blur_px).rgb;
		soft += texture(screen_tex, uv - offs * blur_px).rgb;
		soft += texture(screen_tex, uv + vec2(-offs.y, offs.x) * blur_px).rgb;
		soft += texture(screen_tex, uv - vec2(-offs.y, offs.x) * blur_px).rgb;
		soft *= 0.25;
		col = mix(col, soft, smoothstep(0.72, 1.0, rr) * 0.65);
	}

	// optic glass: gentle cool tint / contrast and deep inner vignette
	col = (col - 0.5) * 1.055 + 0.505;
	col *= vec3(0.985, 1.0, 0.99);
	float vig = smoothstep(0.58, 1.0, rr);
	col *= mix(1.0, 0.22, vig * vig);
	col *= 1.0 - smoothstep(0.90, 0.995, rr) * 0.78;
	// faint lens glint upper-left
	float glint = smoothstep(0.985, 1.0, 1.0 - abs(rr - 0.72) * 14.0)
			* smoothstep(0.35, 0.95, dot(normalize(q + vec2(1e-5)), normalize(vec2(-0.62, -0.78))));
	col += vec3(0.55, 0.72, 0.78) * glint * 0.055 * t;
	// fine reticle-plane noise
	col += (hash(SCREEN_UV * res) - 0.5) * 0.012;

	// ocular housing outside the lens: black gasket, machined bezel, matte tube
	float rim = r - hole;
	vec2 rp = normalize(p + vec2(1e-5));
	float key = pow(max(0.0, dot(rp, normalize(vec2(-0.55, -0.83)))), 2.2);
	float rimlight = pow(max(0.0, dot(rp, normalize(vec2(0.72, 0.69)))), 6.0);
	vec3 housing = vec3(0.009, 0.011, 0.014);
	// inner rubber gasket
	housing = mix(housing, vec3(0.014, 0.016, 0.019), 1.0 - smoothstep(0.0, 0.008, abs(rim - 0.006)));
	// brushed metal bezel ring
	float bez = smoothstep(0.010, 0.014, rim) * (1.0 - smoothstep(0.030, 0.036, rim));
	float rings = 0.5 + 0.5 * sin(rim * 1450.0);
	vec3 metal = vec3(0.050, 0.056, 0.064) + vec3(0.110, 0.118, 0.125) * key
			+ vec3(0.032, 0.035, 0.038) * rings;
	metal += vec3(0.24, 0.26, 0.27) * rimlight * 0.55;
	housing = mix(housing, metal, bez);
	// outer knurled step / body edge
	float body = smoothstep(0.048, 0.053, rim) * (1.0 - smoothstep(0.085, 0.43, rim));
	vec3 bodyc = vec3(0.020, 0.023, 0.027) + vec3(0.045, 0.050, 0.055) * key;
	housing = mix(housing, bodyc, body);
	housing *= 1.0 - 0.55 * smoothstep(0.42, 0.95, rim);
	// soft contact shadow where the housing meets the glass
	float lip = (1.0 - smoothstep(0.0, 0.010, abs(rim))) * 0.85;
	vec3 glass = col * (1.0 - lip);
	vec3 out_col = mix(housing, glass, inside);
	COLOR = vec4(out_col, 1.0);
}
"""

const HAND_ANCHORS := {
	"pistol": {
		"r_pos": Vector3(0.026, -0.018, 0.008),
		"r_basis": Basis(Vector3(0, -1, 0), Vector3(0.878, 0, 0.479), Vector3(-0.479, 0, 0.878)),
		"l_pos": Vector3(-0.022, -0.026, -0.008),
		"l_basis": Basis(Vector3(0, 1, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1)),
	},
	"ak47": {
		"r_pos": Vector3(0.026, -0.024, 0.010),
		"r_basis": Basis(Vector3(0, -1, 0), Vector3(0.878, 0, 0.479), Vector3(-0.479, 0, 0.878)),
		"l_pos": Vector3(-0.012, 0.090, -0.232),
		"l_basis": Basis(Vector3(0, 0, -1), Vector3(0, -1, 0), Vector3(-1, 0, 0)),
	},
	"sniper": {
		"r_pos": Vector3(0.026, -0.026, 0.010),
		"r_basis": Basis(Vector3(0, -1, 0), Vector3(0.878, 0, 0.479), Vector3(-0.479, 0, 0.878)),
		"l_pos": Vector3(-0.012, 0.060, -0.228),
		"l_basis": Basis(Vector3(0, 0, -1), Vector3(0, -1, 0), Vector3(-1, 0, 0)),
	},
}


class HandRig:
	# Riposte skinned 16-bone hand (palm + 4 fingers x 3 phalanges + thumb metacarpal/proximal/distal).
	# Hand-local frame: fingers -Z, back of hand +Y, thumb side = side * X (+1 left, -1 right).
	const DIGIT_BONES := [
		["IndexBase", "IndexMid", "IndexTip"],
		["MiddleBase", "MiddleMid", "MiddleTip"],
		["RingBase", "RingMid", "RingTip"],
		["PinkyBase", "PinkyMid", "PinkyTip"],
	]
	const DIGIT_CONV := [0.0, 0.04, 0.09, 0.16]
	const THUMB_DIR := Vector3(0.6, -0.05, -0.8)
	const THUMB_NAIL := Vector3(0.9, 0.4, 0.15)

	var root: Node3D
	var side := 1
	var skeleton: Skeleton3D
	var digit_bones: Array = []
	var thumb_meta := -1
	var thumb_prox := -1
	var thumb_dist := -1
	var thumb_rest := Quaternion.IDENTITY
	var phase := 0.0

	func _init(parent: Node3D, p_side: int, mats: Dictionary) -> void:
		side = p_side
		root = Node3D.new()
		root.name = "HandRig"
		parent.add_child(root)
		var path := "res://assets/models/fp_hand_%s.glb" % ("l" if side > 0 else "r")
		var inst: Node3D = (load(path) as PackedScene).instantiate()
		root.add_child(inst)
		skeleton = inst.find_child("Skeleton3D", true, false) as Skeleton3D
		var glove: Material = mats.glove
		for mi in inst.find_children("*", "MeshInstance3D", true, false):
			var mesh_inst: MeshInstance3D = mi
			mesh_inst.material_override = glove
			mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		digit_bones.clear()
		for names in DIGIT_BONES:
			var row: Array = []
			for bone_name in names:
				row.append(skeleton.find_bone(bone_name))
			digit_bones.append(row)
		thumb_meta = skeleton.find_bone("ThumbMeta")
		thumb_prox = skeleton.find_bone("ThumbProx")
		thumb_dist = skeleton.find_bone("ThumbDist")
		thumb_rest = _thumb_rest_q(side)

	func _thumb_rest_q(s: int) -> Quaternion:
		var z := Vector3(-THUMB_DIR.x * s, -THUMB_DIR.y, -THUMB_DIR.z).normalized()
		var y := Vector3(THUMB_NAIL.x * s, THUMB_NAIL.y, THUMB_NAIL.z)
		y = (y - z * y.dot(z)).normalized()
		var x := y.cross(z)
		return Basis(x, y, z).get_rotation_quaternion()

	func _thumb_q(T: Array) -> Quaternion:
		var t2: float = float(T[2]) if T.size() > 2 else 0.0
		var t3: float = float(T[3]) if T.size() > 3 else 0.0
		var t4: float = float(T[4]) if T.size() > 4 else 0.0
		var out := Quaternion(Vector3(0, 1, 0), t2 * side)
		var d := Vector3(THUMB_DIR.x * side, THUMB_DIR.y, THUMB_DIR.z).normalized()
		d = out * d
		var axis := Vector3(0, 1, 0).cross(d)
		if axis.length_squared() > 1e-8:
			out = Quaternion(axis.normalized(), t3) * out
		out = out * thumb_rest
		out = out * Quaternion(Vector3(0, 0, 1), side * (0.5 * t2 + 0.3 * t3 + t4))
		if T.size() > 7 and (float(T[5]) != 0.0 or float(T[6]) != 0.0 or float(T[7]) != 0.0):
			var e := Quaternion(Vector3(1, 0, 0), float(T[5])) * Quaternion(Vector3(0, 1, 0), float(T[6]) * side) * Quaternion(Vector3(0, 0, 1), float(T[7]) * side)
			out = e * out
		return out

	func set_pose(curls: Array, thumb: Array, spread := 0.0, press := 0.0, trig := 0.0) -> void:
		for i in 4:
			var F: Array = curls[i] if i < curls.size() else curls[curls.size() - 1]
			var fl: float = clampf(float(F[0]) + trig * 0.22, -0.45 if i == 0 else -0.15, 1.6)
			var yaw: float = ((1.5 - float(i)) * spread - float(DIGIT_CONV[i]) * maxf(0.0, fl)) * -float(side)
			var bones: Array = digit_bones[i]
			skeleton.set_bone_pose_rotation(bones[0], Quaternion(Vector3(1, 0, 0), -fl) * Quaternion(Vector3(0, 1, 0), yaw))
			var mid: float = clampf(float(F[1]) + trig * 0.42, 0.0, 1.92)
			skeleton.set_bone_pose_rotation(bones[1], Quaternion(Vector3(1, 0, 0), -mid))
			var tip: float = clampf(minf(float(F[2]) + trig * 0.18, float(F[1]) + 0.1), 0.0, 1.4)
			skeleton.set_bone_pose_rotation(bones[2], Quaternion(Vector3(1, 0, 0), -tip))
		var T: Array = [0.0, 0.0, 0.0, 0.0, 0.0]
		for s in mini(thumb.size(), 5):
			T[s] = float(thumb[s])
		skeleton.set_bone_pose_rotation(thumb_meta, _thumb_q(T))
		skeleton.set_bone_pose_rotation(thumb_prox, Quaternion(Vector3(1, 0, 0), -float(T[0]) - press * 0.3))
		skeleton.set_bone_pose_rotation(thumb_dist, Quaternion(Vector3(1, 0, 0), -float(T[1]) - press * 0.45))


var sway_root: Node3D
var play_root: Node3D
var ads_root: Node3D
var mount_root: Node3D
var anim: AnimationPlayer
var flash_root: Node3D
var flash_light: OmniLight3D
var holders := {}
var muzzles := {}
var hand_rigs := {}
var arms := {}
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
var _glove_mat: StandardMaterial3D
var _sleeve_mat: StandardMaterial3D
var _team_mat: StandardMaterial3D
var _flash_scale := 1.0
var _weapon_index := 0
var _time := 0.0
var _trigger_pulse := 0.0
var _scope_layer: CanvasLayer
var _scope_rect: ColorRect
var _scope_mat: ShaderMaterial
var _scope_strength := 0.0
var _scope_kick := 0.0
const ARM_LU := 0.34
const ARM_LF := 0.33
const ARM_REACH := 0.965
const ARM_MINLEN := 0.235
const WRIST_OFF := 0.056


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

	# FP gear atlas: Assault poly camo on the sleeves, knit/synthetic tiles on
	# gloves, cuffs and palms (Riposte MIT recipe, baked by gen_fp_gear_textures.py).
	var gear_albedo: Texture2D = load("res://assets/textures/fp_gear_albedo.png")
	var gear_normal: Texture2D = load("res://assets/textures/fp_gear_normal.png")
	_glove_mat = _mat(Color("#33362d"), 0.88)
	_glove_mat.albedo_texture = gear_albedo
	_glove_mat.vertex_color_use_as_albedo = true
	_glove_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glove_mat.metallic_specular = 0.20
	_glove_mat.normal_enabled = true
	_glove_mat.normal_texture = gear_normal
	_glove_mat.normal_scale = 0.38
	_sleeve_mat = _mat(Color(0.80, 0.82, 0.72), 0.94)
	_sleeve_mat.albedo_texture = gear_albedo
	_sleeve_mat.vertex_color_use_as_albedo = true
	_sleeve_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_sleeve_mat.metallic_specular = 0.10
	_sleeve_mat.normal_enabled = true
	_sleeve_mat.normal_texture = gear_normal
	_sleeve_mat.normal_scale = 0.45
	_team_mat = _mat(WA.TEAM_COLORS.ALPHA.main, 0.90)

	for w in WA.WEAPONS:
		_build_gun(w)

	_build_flash()
	_build_scope_overlay()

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


## Skinned Riposte sleeve + glove cuff (5-bone chain, deformed in _update_arm).
func _build_arm(side: int, mats: Dictionary) -> Dictionary:
	var path := "res://assets/models/fp_arm_%s.glb" % ("l" if side > 0 else "r")
	var root: Node3D = (load(path) as PackedScene).instantiate()
	root.name = "Arm_L" if side > 0 else "Arm_R"
	sway_root.add_child(root)
	var skel := root.find_child("Skeleton3D", true, false) as Skeleton3D
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst: MeshInstance3D = mi
		mesh_inst.material_override = mats.sleeve if mesh_inst.name == "SleeveMesh" else mats.glove
		_no_shadow(mesh_inst)
	var bone_names := ["Up", "Elbow", "Fore", "Twist", "Wrist", "Hand"]
	var bones: Array = []
	for bone_name in bone_names:
		bones.append(skel.find_bone(bone_name))
	return {
		"root": root, "skel": skel, "bones": bones, "side": side,
		"last_n": Vector3(-1, 0, 0),
	}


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

	var anchors: Dictionary = HAND_ANCHORS.get(w.id, HAND_ANCHORS["pistol"])
	var mats := {"glove": _glove_mat, "sleeve": _sleeve_mat}
	# --- right hand (trigger hand) ---
	var r_rig := HandRig.new(holder, -1, mats)
	r_rig.root.name = "RightHand"
	r_rig.root.position = anchors.r_pos
	r_rig.root.basis = anchors.r_basis

	# --- left hand (support hand, animated off-hand layer) ---
	var left_support := Node3D.new()
	left_support.name = "LeftSupport"
	left_support.position = anchors.l_pos
	holder.add_child(left_support)
	var left_hand := Node3D.new()
	left_hand.name = "LeftHand"
	left_support.add_child(left_hand)
	var l_rig := HandRig.new(left_hand, 1, mats)
	l_rig.root.name = "LeftHandRig"
	l_rig.root.position = Vector3.ZERO
	l_rig.root.basis = anchors.l_basis

	hand_rigs[w.id] = {"r": r_rig, "l": l_rig}
	var arm_r := _build_arm(-1, mats)
	arm_r["shoulder"] = Vector3(0.20, -0.24, 0.02)
	arm_r["pole"] = Vector3(0.70, -0.85, 0.10)
	arm_r["rig"] = r_rig
	var arm_l := _build_arm(1, mats)
	arm_l["shoulder"] = Vector3(-0.20, -0.24, 0.02)
	arm_l["pole"] = Vector3(-0.60, -0.85, 0.12)
	arm_l["rig"] = l_rig
	arms[w.id] = {"r": arm_r, "l": arm_l}
	_set_hand_base_pose(w.id)


func _hand_curl_base(id: String, is_left: bool) -> Dictionary:
	# Finger flexions and thumb chains come from Riposte's MIT hand poses (ptrig/psup/trigger/support).
	if is_left:
		if id == "pistol":
			return {
				"c": [[1.15, 1.25, 0.85], [1.25, 1.35, 0.90], [1.25, 1.35, 0.90], [1.25, 1.35, 0.90]],
				"t": [0.45, 0.0, 0.2, 0.34, -1.5], "spread": 0.0,
			}
		return {
			"c": [[0.85, 1.0, 0.7], [1.0, 1.15, 0.75], [1.0, 1.15, 0.75], [1.1, 1.2, 0.8]],
			"t": [0.1, 0.1, 0.3, 0.9, 0.0], "spread": 0.0,
		}
	if id == "pistol":
		return {
			"c": [[0.30, 0.55, 0.30], [1.35, 1.55, 1.0], [1.35, 1.55, 1.0], [1.35, 1.55, 1.0]],
			"t": [0.42, 0.63, 0.335, 1.04, -2.5], "spread": 0.0,
		}
	return {
		"c": [[0.32, 0.50, 0.30], [1.3, 1.5, 0.95], [1.3, 1.5, 0.95], [1.3, 1.5, 0.95]],
		"t": [0.28, 0.86, 1.4, 0.94, 2.05], "spread": 0.0,
	}


func _set_hand_base_pose(id: String) -> void:
	var hr: Dictionary = hand_rigs[id]
	var rb := _hand_curl_base(id, false)
	(hr.r as HandRig).set_pose(rb.c, rb.t, rb.spread)
	var lb := _hand_curl_base(id, true)
	(hr.l as HandRig).set_pose(lb.c, lb.t, lb.spread)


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
	flash_light = OmniLight3D.new()
	flash_light.light_color = Color("#ffd58a")
	flash_light.light_energy = 2.4
	flash_light.omni_range = 4.0
	flash_light.omni_attenuation = 1.6
	flash_light.position = Vector3.ZERO
	flash_root.add_child(flash_light)


func _build_scope_overlay() -> void:
	_scope_layer = CanvasLayer.new()
	_scope_layer.name = "ScopeLayer"
	_scope_layer.layer = 0
	add_child(_scope_layer)
	_scope_rect = ColorRect.new()
	_scope_rect.name = "ScopeLens"
	_scope_rect.color = Color.WHITE
	_scope_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = SCOPE_SHADER
	_scope_mat = ShaderMaterial.new()
	_scope_mat.shader = sh
	_scope_mat.set_shader_parameter("strength", 0.0)
	_scope_mat.set_shader_parameter("lens_radius", 0.445)
	_scope_mat.set_shader_parameter("kick", 0.0)
	_scope_rect.material = _scope_mat
	_scope_layer.add_child(_scope_rect)
	_scope_layer.visible = false
	# make sure the color rect fills the viewport after it enters the tree
	_scope_rect.anchor_right = 1.0
	_scope_rect.anchor_bottom = 1.0
	_scope_rect.offset_left = 0.0
	_scope_rect.offset_top = 0.0
	_scope_rect.offset_right = 0.0
	_scope_rect.offset_bottom = 0.0


func set_team(team: String) -> void:
	var tc: Dictionary = WA.TEAM_COLORS.get(team, WA.TEAM_COLORS.ALPHA)
	if _team_mat:
		_team_mat.albedo_color = tc.main


func set_weapon(id: String, animate := true) -> void:
	weapon = id
	for k in holders:
		holders[k].visible = k == weapon
	for k in arms:
		var pair: Dictionary = arms[k]
		var on: bool = k == weapon
		pair["r"]["root"].visible = on
		pair["l"]["root"].visible = on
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
	_scope_strength = 0.0
	_scope_kick = 0.0
	_scope_layer.visible = false
	_set_hand_base_pose(weapon)


func ads_eased() -> float:
	return ads_weight * ads_weight * (3.0 - 2.0 * ads_weight)


func add_look(amount: Vector2) -> void:
	_sway_target += Vector2(-amount.x, -amount.y) * 55.0
	_sway_target = _sway_target.clamp(Vector2(-5.0, -5.0), Vector2(5.0, 5.0))


func kick(strength: float) -> void:
	_recoil_vel += Vector3(randf_range(-0.22, 0.22) * strength, 0.62 * strength, 0.55 * strength)
	if weapon == "sniper":
		_scope_kick = maxf(_scope_kick, 0.55 + 0.25 * strength)
	_trigger_pulse = 1.0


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
	_trigger_pulse = 1.0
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


func _process(delta: float) -> void:
	# CanvasLayer does not inherit Node3D visibility: keep the scope overlay in sync.
	# Also settle ADS state while the viewmodel is hidden (third-person/free-cam)
	# so the HUD scope overlay cannot linger after leaving first person.
	if not visible or not is_visible_in_tree():
		ads_weight = move_toward(ads_weight, 0.0, delta * 12.0)
		_scope_strength = 0.0
		_scope_kick = 0.0
		if _scope_mat:
			_scope_mat.set_shader_parameter("strength", 0.0)
		if _scope_layer and _scope_layer.visible:
			_scope_layer.visible = false
	elif _scope_layer and _scope_strength > 0.004:
		_scope_layer.visible = true


func _smooth_sine(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


func _animate_hands(delta: float, aw: float) -> void:
	_time += delta
	_trigger_pulse = maxf(_trigger_pulse - delta * 7.5, 0.0)
	var hr: Dictionary = hand_rigs.get(weapon, {})
	if hr.is_empty():
		return
	var r_rig: HandRig = hr.r
	var l_rig: HandRig = hr.l
	var rb := _hand_curl_base(weapon, false)
	var lb := _hand_curl_base(weapon, true)
	var breathe := sin(_time * 1.35) * 0.018 + sin(_time * 2.1 + 0.7) * 0.008
	var rc: Array = []
	for i in 4:
		var src: Array = rb.c[i]
		rc.append([float(src[0]) + breathe * 0.5, float(src[1]) + breathe * 0.4, float(src[2]) + breathe * 0.3])
	var rt: Array = []
	var rbt: Array = rb.t
	for s in 5:
		rt.append(float(rbt[s]) + (breathe * 0.25 if s < 2 else 0.0))
	r_rig.set_pose(rc, rt, rb.spread, 0.0, _trigger_pulse)

	# left hand: opens to reach magazines on reloads, relaxes during draw
	var open_k := 0.0
	var clip_len := maxf(anim.current_animation_length, 0.001)
	var clip_pos := anim.current_animation_position
	if _oneshot == "reload" and anim.current_animation.begins_with("%s/" % weapon):
		var u := clampf(clip_pos / clip_len, 0.0, 1.0)
		open_k = _smooth_sine(clampf(u / 0.18, 0.0, 1.0)) * (1.0 - _smooth_sine(clampf((u - 0.42) / 0.22, 0.0, 1.0)))
	elif _oneshot == "draw" and anim.current_animation.begins_with("%s/" % weapon):
		var u2 := clampf(clip_pos / clip_len, 0.0, 1.0)
		open_k = 1.0 - _smooth_sine(clampf(u2 / 0.45, 0.0, 1.0))
	elif _oneshot == "fire" and weapon == "sniper":
		var u3 := clampf(clip_pos / clip_len, 0.0, 1.0)
		open_k = 0.35 * _smooth_sine(clampf((u3 - 0.35) / 0.2, 0.0, 1.0)) * (1.0 - _smooth_sine(clampf((u3 - 0.78) / 0.15, 0.0, 1.0)))
	var relax := 1.0 - 0.82 * open_k + breathe
	var lc: Array = []
	for i in 4:
		var ls: Array = lb.c[i]
		lc.append([float(ls[0]) * relax, float(ls[1]) * relax, float(ls[2]) * relax])
	var lt: Array = []
	var lbt: Array = lb.t
	for s in 5:
		lt.append(float(lbt[s]) * (1.0 - 0.45 * open_k) + (breathe * 0.25 if s < 2 else 0.0))
	l_rig.set_pose(lc, lt, lb.spread + open_k * 0.6)


func _update_arms(id: String) -> void:
	var pair: Dictionary = arms.get(id, {})
	if pair.is_empty():
		return
	var show: bool = ads_root.visible
	pair["r"]["root"].visible = show
	pair["l"]["root"].visible = show
	if not show:
		return
	var aw := ads_eased()
	var shoulder_shift := Vector3(0.0, 0.015 * aw, -0.045 * aw)
	_update_arm(pair.r, shoulder_shift)
	_update_arm(pair.l, shoulder_shift)


func _update_arm(arm: Dictionary, shoulder_shift: Vector3) -> void:
	var rig: HandRig = arm["rig"]
	var local_xf: Transform3D = sway_root.global_transform.affine_inverse() * rig.root.global_transform
	var H: Vector3 = local_xf.origin
	var Qh: Quaternion = local_xf.basis.orthonormalized().get_rotation_quaternion()
	# Wrist joint sits 5.6 cm behind the palm origin along the hand's +Z axis.
	var W: Vector3 = H + Qh * Vector3(0.0, 0.0, WRIST_OFF)
	var S0: Vector3 = (arm["shoulder"] as Vector3) + shoulder_shift
	var pole: Vector3 = S0 + (arm["pole"] as Vector3)
	var side: int = int(arm["side"])
	var d := W - S0
	var dist := d.length()
	if dist < 0.001:
		return
	var dir := d / dist
	# Riposte elbowAt: scapula slides forward/back to keep the arm within its anatomical reach.
	var oS := S0
	var max_len := (ARM_LU + ARM_LF) * ARM_REACH
	if dist > max_len:
		oS += dir * (dist - max_len)
		dist = max_len
	elif dist < ARM_MINLEN:
		oS += dir * (dist - ARM_MINLEN)
		dist = ARM_MINLEN
	var cos_a := clampf((ARM_LU * ARM_LU + dist * dist - ARM_LF * ARM_LF) / (2.0 * ARM_LU * dist), -1.0, 1.0)
	var sin_a := sqrt(maxf(1.0 - cos_a * cos_a, 0.0))
	var p := pole - oS
	p -= dir * p.dot(dir)
	if p.length_squared() < 1e-8:
		p = Vector3(0.0, -1.0, 0.0) - dir * dir.dot(Vector3(0.0, -1.0, 0.0))
	p = p.normalized()
	var E := oS + dir * (ARM_LU * cos_a) + p * (ARM_LU * sin_a)

	# Riposte armFrames: upper arm / elbow helper / forearm / forearm twist / wrist follow the limb,
	# with the elbow-helper and twist bones smoothly blending the two adjacent orientations.
	var du := (E - oS).normalized()
	var df := (W - E).normalized()
	var n := du.cross(df)
	var last_n: Vector3 = arm["last_n"]
	if n.length_squared() < 1e-6:
		n = last_n
	else:
		n = n.normalized()
	if n.dot(last_n) < -0.2:
		n = n.lerp(last_n, 0.5).normalized()
	arm["last_n"] = n
	var y := -n * float(side)
	var z := -du
	var x := y.cross(z)
	var q_up := Basis(x, y, z).get_rotation_quaternion()
	z = -df
	x = y.cross(z)
	var q_fo := Basis(x, y, z).get_rotation_quaternion()
	var q_el := q_up.slerp(q_fo, 0.5)
	var yw := Qh * Vector3(0.0, 1.0, 0.0)
	yw -= z * yw.dot(z)
	if yw.length_squared() < 1e-6:
		yw = q_fo * Vector3(0.0, 1.0, 0.0)
	yw = yw.normalized()
	x = yw.cross(z)
	var q_wr := Basis(x, yw, z).get_rotation_quaternion()
	var q_tw := q_fo.slerp(q_wr, 0.5)

	var skel: Skeleton3D = arm["skel"]
	var bones: Array = arm["bones"]
	skel.set_bone_pose_position(bones[0], oS)
	skel.set_bone_pose_rotation(bones[0], q_up)
	skel.set_bone_pose_position(bones[1], E)
	skel.set_bone_pose_rotation(bones[1], q_el)
	skel.set_bone_pose_position(bones[2], E)
	skel.set_bone_pose_rotation(bones[2], q_fo)
	skel.set_bone_pose_position(bones[3], (E + W) * 0.5)
	skel.set_bone_pose_rotation(bones[3], q_tw)
	skel.set_bone_pose_position(bones[4], W)
	skel.set_bone_pose_rotation(bones[4], q_wr)
	skel.set_bone_pose_position(bones[5], H)
	skel.set_bone_pose_rotation(bones[5], Qh)


func update(delta: float, speed: float, grounded: bool) -> void:
	_time += delta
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
	# sniper: the rifle rises into the scope, then hides once the ocular overlay has fully closed
	ads_root.visible = not (bool(w.scope) and ads_target and ads_weight > 0.94)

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

	# --- muzzle flash timer / light ---
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			flash_root.visible = false
	if flash_light:
		flash_light.light_energy = 2.4 if flash_root.visible else 0.0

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

	_animate_hands(delta, aw)
	_update_arms(weapon)

	# --- optical scope overlay ---
	_scope_kick = move_toward(_scope_kick, 0.0, delta * 2.8)
	if bool(w.scope):
		_scope_strength = smoothstep(0.35, 0.97, aw)
	else:
		_scope_strength = 0.0
	if _scope_mat:
		_scope_mat.set_shader_parameter("strength", _scope_strength)
		_scope_mat.set_shader_parameter("kick", _scope_kick)
	if _scope_layer:
		var show: bool = visible and is_visible_in_tree() and _scope_strength > 0.004
		_scope_layer.visible = show
