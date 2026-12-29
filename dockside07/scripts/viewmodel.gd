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
	var root: Node3D
	var side := 1
	var fingers: Array = []
	var thumb_root: Node3D
	var thumb_joints: Array = []
	var base_mats: Dictionary = {}
	var phase := 0.0

	func _init(parent: Node3D, p_side: int, mats: Dictionary) -> void:
		side = p_side
		base_mats = mats
		root = Node3D.new()
		root.name = "HandRig"
		parent.add_child(root)
		var glove: Material = mats.glove
		var plate: Material = mats.plate
		var rubber: Material = mats.rubber
		var team: Material = mats.team

		# --- palm / back-of-hand shell / reinforced panels ---
		var unit := SphereMesh.new()
		unit.radius = 0.5
		unit.height = 1.0
		unit.radial_segments = 16
		unit.rings = 8
		_add_mesh(unit, glove, Vector3(0, 0, 0.003), Vector3(0.090, 0.043, 0.108))
		_add_mesh(unit, glove, Vector3(side * 0.028, -0.009, -0.010), Vector3(0.046, 0.036, 0.058))
		_add_mesh(unit, plate, Vector3(0, 0.016, -0.004), Vector3(0.074, 0.021, 0.072))
		_add_mesh(unit, rubber, Vector3(0, -0.015, -0.006), Vector3(0.072, 0.016, 0.074))
		# knuckle guard pads
		var xs := [side * 0.030, side * 0.010, -side * 0.010, -side * 0.030]
		for x in xs:
			_add_mesh(unit, plate, Vector3(x, 0.020, -0.041), Vector3(0.016, 0.011, 0.019))

		# --- four articulated fingers (proximal / middle / distal) ---
		var lens := [0.038, 0.028, 0.022]
		var rads := [0.0092, 0.0084, 0.0076]
		for i in 4:
			var j0 := Node3D.new()
			j0.name = "Finger%d" % i
			j0.position = Vector3(xs[i], 0.001, -0.048)
			root.add_child(j0)
			var j1 := Node3D.new()
			j1.position = Vector3(0, 0, -lens[0])
			j0.add_child(j1)
			var j2 := Node3D.new()
			j2.position = Vector3(0, 0, -lens[1])
			j1.add_child(j2)
			var joints := [j0, j1, j2]
			for seg in 3:
				var cap := CapsuleMesh.new()
				cap.radius = rads[seg]
				cap.height = lens[seg] + rads[seg] * 1.55
				cap.radial_segments = 8
				cap.rings = 2
				var mi := MeshInstance3D.new()
				mi.mesh = cap
				mi.material_override = rubber if seg == 2 else glove
				mi.position = Vector3(0, 0, -lens[seg] * 0.5)
				mi.rotation.x = PI * 0.5
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				joints[seg].add_child(mi)
			fingers.append(joints)

		# --- thumb opposing chain ---
		thumb_root = Node3D.new()
		thumb_root.name = "Thumb"
		thumb_root.position = Vector3(side * 0.038, -0.008, -0.012)
		thumb_root.rotation = Vector3(-0.18, side * 0.86, side * 0.22)
		root.add_child(thumb_root)
		var t0 := Node3D.new()
		thumb_root.add_child(t0)
		var t1 := Node3D.new()
		t1.position = Vector3(0, 0, -0.034)
		t0.add_child(t1)
		var t2 := Node3D.new()
		t2.position = Vector3(0, 0, -0.027)
		t1.add_child(t2)
		var tjoints := [t0, t1, t2]
		var tlens := [0.034, 0.027, 0.022]
		var trads := [0.0105, 0.0096, 0.0085]
		for seg in 3:
			var cap := CapsuleMesh.new()
			cap.radius = trads[seg]
			cap.height = tlens[seg] + trads[seg] * 1.55
			cap.radial_segments = 8
			cap.rings = 2
			var mi := MeshInstance3D.new()
			mi.mesh = cap
			mi.material_override = rubber if seg == 2 else glove
			mi.position = Vector3(0, 0, -tlens[seg] * 0.5)
			mi.rotation.x = PI * 0.5
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			tjoints[seg].add_child(mi)
		thumb_joints = tjoints

		# wrist / gauntlet cuff is part of the arm rig so it follows the forearm

	func _add_mesh(mesh: Mesh, mat: Material, pos: Vector3, scl: Vector3) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = pos
		mi.scale = scl
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		return mi

	func set_pose(curls: Array, thumb_curls: Array, spread := 0.0) -> void:
		for i in fingers.size():
			var joints: Array = fingers[i]
			var c: Array = curls[i] if i < curls.size() else curls[curls.size() - 1]
			for s in 3:
				var j: Node3D = joints[s]
				j.rotation.x = -float(c[s])
				if s == 0:
					j.rotation.y = side * spread * (1.5 - float(i)) * 0.35
				if s == 1:
					j.rotation.z = 0.0
		for s in 3:
			var tj: Node3D = thumb_joints[s]
			tj.rotation.x = -float(thumb_curls[s])
		# subtle thumb opposition: pad turns slightly toward the palm
		thumb_root.rotation.z = side * (0.22 + float(thumb_curls[2]) * 0.25)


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
var _plate_mat: StandardMaterial3D
var _rubber_mat: StandardMaterial3D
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
var _sleeve_mesh: ArrayMesh
var _upper_mesh: ArrayMesh
var _cuff_mesh: ArrayMesh
var _cuff_band_mesh: ArrayMesh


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

	_glove_mat = _mat(Color("#20231e"), 0.95)
	_plate_mat = _mat(Color("#30352b"), 0.88)
	_rubber_mat = _mat(Color("#121412"), 0.82)
	_sleeve_mat = _mat(Color("#3a4132"), 0.97)
	_sleeve_mat.vertex_color_use_as_albedo = true
	_team_mat = _mat(WA.TEAM_COLORS.ALPHA.main, 0.90)
	_glove_mat.metallic_specular = 0.18
	_plate_mat.metallic_specular = 0.25
	_rubber_mat.metallic_specular = 0.28
	_sleeve_mat.metallic_specular = 0.10
	_sleeve_mesh = _build_sleeve_mesh("forearm")
	_upper_mesh = _build_sleeve_mesh("upper")
	_cuff_mesh = _build_sleeve_mesh("cuff")
	_cuff_band_mesh = _build_sleeve_mesh("cuff_band")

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


## Smooth tapered cloth sleeve tube along local -Z (0 = wrist, -1 = elbow).
func _build_sleeve_mesh(kind: String) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 16
	var zs: Array
	var radii: Array
	if kind == "forearm":
		zs = [0.0, -0.06, -0.14, -0.24, -0.36, -0.48, -0.60, -0.72, -0.84, -0.94, -1.0]
		radii = [0.0355, 0.0365, 0.0375, 0.0385, 0.0395, 0.0405, 0.042, 0.0435, 0.0455, 0.0475, 0.049]
	elif kind == "upper":
		zs = [0.0, -0.06, -0.14, -0.24, -0.36, -0.48, -0.60, -0.72, -0.84, -0.94, -1.0]
		radii = [0.046, 0.047, 0.048, 0.049, 0.050, 0.051, 0.052, 0.0525, 0.053, 0.053, 0.053]
	elif kind == "cuff":
		zs = [0.052, 0.032, 0.010, -0.012, -0.036, -0.058, -0.078, -0.090]
		radii = [0.0350, 0.0382, 0.0402, 0.0410, 0.0405, 0.0398, 0.0392, 0.0390]
	else:
		zs = [-0.046, -0.050, -0.060, -0.064]
		radii = [0.0410, 0.0417, 0.0417, 0.0410]
	var nrings := zs.size()
	for i in nrings:
		var z: float = zs[i]
		var base_r: float = radii[i]
		for j in range(sides + 1):
			var a := TAU * float(j) / float(sides)
			var wrinkle := 1.0 + 0.030 * sin(float(i) * 1.9 + a * 2.0) + 0.016 * sin(float(i) * 3.7 + a * 3.0)
			if kind == "cuff_band" or kind == "cuff":
				wrinkle = 1.0
			var rr := base_r * wrinkle
			var pos := Vector3(cos(a) * rr, sin(a) * rr, z)
			var shade := 0.86 + 0.10 * sin(float(i) * 1.4 + a * 2.0) + 0.05 * sin(a * 5.0 + float(i))
			st.set_normal(Vector3(cos(a), sin(a), 0.0))
			st.set_color(Color(shade, shade, shade))
			st.set_uv(Vector2(float(j) / float(sides) * 2.0, absf(z)))
			st.add_vertex(pos)
	for i in range(nrings - 1):
		for j in sides:
			var a := i * (sides + 1) + j
			var b := (i + 1) * (sides + 1) + j
			var c := i * (sides + 1) + j + 1
			var d := (i + 1) * (sides + 1) + j + 1
			st.add_index(a); st.add_index(b); st.add_index(c)
			st.add_index(b); st.add_index(d); st.add_index(c)
	var mesh := st.commit()
	return mesh


func _build_arm(mats: Dictionary) -> Dictionary:
	var fore := MeshInstance3D.new()
	fore.name = "Forearm"
	fore.mesh = _sleeve_mesh
	fore.material_override = _sleeve_mat
	_no_shadow(fore)
	sway_root.add_child(fore)
	var upper := MeshInstance3D.new()
	upper.name = "UpperArm"
	upper.mesh = _upper_mesh
	upper.material_override = _sleeve_mat
	_no_shadow(upper)
	sway_root.add_child(upper)
	var cuff := MeshInstance3D.new()
	cuff.name = "GloveCuff"
	cuff.mesh = _cuff_mesh
	cuff.material_override = _rubber_mat
	_no_shadow(cuff)
	sway_root.add_child(cuff)
	var band := MeshInstance3D.new()
	band.name = "TeamBand"
	band.mesh = _cuff_band_mesh
	band.material_override = _team_mat
	_no_shadow(band)
	sway_root.add_child(band)
	return {"fore": fore, "upper": upper, "cuff": cuff, "band": band}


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
	var mats := {
		"glove": _glove_mat, "plate": _plate_mat, "rubber": _rubber_mat, "team": _team_mat,
	}
	# --- right hand (trigger hand) ---
	var r_rig := HandRig.new(holder, -1, mats)
	r_rig.root.name = "RightHand"
	r_rig.root.position = anchors.r_pos
	r_rig.root.basis = anchors.r_basis

	# --- left hand (support hand, animated off-hand layer) ---
	var l_pos: Vector3 = anchors.l_pos
	var l_basis: Basis = anchors.l_basis
	var left_support := Node3D.new()
	left_support.name = "LeftSupport"
	left_support.position = l_pos
	holder.add_child(left_support)
	var left_hand := Node3D.new()
	left_hand.name = "LeftHand"
	left_support.add_child(left_hand)
	var l_rig := HandRig.new(left_hand, 1, mats)
	l_rig.root.name = "LeftHandRig"
	l_rig.root.position = Vector3.ZERO
	l_rig.root.basis = l_basis

	hand_rigs[w.id] = {"r": r_rig, "l": l_rig}
	var arm_r := _build_arm(mats)
	arm_r["shoulder"] = Vector3(0.24, -0.34, 0.07)
	arm_r["pole"] = Vector3(0.75, -1.0, 0.15)
	arm_r["rig"] = r_rig
	var arm_l := _build_arm(mats)
	arm_l["shoulder"] = Vector3(-0.24, -0.34, 0.07)
	arm_l["pole"] = Vector3(-0.75, -1.0, 0.15)
	arm_l["rig"] = l_rig
	arms[w.id] = {"r": arm_r, "l": arm_l}
	_set_hand_base_pose(w.id)


func _hand_curl_base(id: String, is_left: bool) -> Dictionary:
	if is_left:
		if id == "pistol":
			return {
				"c": [[0.78, 0.98, 0.52], [0.82, 1.02, 0.56], [0.84, 1.02, 0.56], [0.86, 1.00, 0.54]],
				"t": [0.34, 0.52, 0.42], "spread": 0.0,
			}
		return {
			"c": [[0.96, 1.12, 0.62], [1.00, 1.18, 0.66], [1.02, 1.18, 0.66], [1.04, 1.16, 0.62]],
			"t": [0.42, 0.62, 0.48], "spread": 0.0,
		}
	if id == "pistol":
		return {
			"c": [[0.72, 1.04, 0.44], [1.16, 1.38, 0.66], [1.20, 1.42, 0.68], [1.18, 1.38, 0.62]],
			"t": [0.34, 0.56, 0.46], "spread": 0.0,
		}
	return {
		"c": [[0.50, 0.84, 0.32], [1.14, 1.34, 0.66], [1.18, 1.38, 0.68], [1.16, 1.34, 0.62]],
		"t": [0.36, 0.58, 0.46], "spread": 0.0,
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
		pair["r"]["fore"].visible = on
		pair["r"]["upper"].visible = on
		pair["r"]["cuff"].visible = on
		pair["r"]["band"].visible = on
		pair["l"]["fore"].visible = on
		pair["l"]["upper"].visible = on
		pair["l"]["cuff"].visible = on
		pair["l"]["band"].visible = on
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
		var add_pulse := 0.0
		if i == 0:
			add_pulse = _trigger_pulse * 0.24
		rc.append([float(src[0]) + add_pulse + breathe * 0.5, float(src[1]) + add_pulse * 0.8 + breathe * 0.4, float(src[2]) + add_pulse * 0.5 + breathe * 0.3])
	var rt: Array = []
	for s in 3:
		rt.append(float(rb.t[s]) + _trigger_pulse * 0.06 + breathe * 0.3)
	r_rig.set_pose(rc, rt, rb.spread)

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
	for s in 3:
		lt.append(float(lb.t[s]) * (1.0 - 0.45 * open_k) + breathe * 0.3)
	l_rig.set_pose(lc, lt, lb.spread + open_k * 0.6)


func _update_arms(id: String) -> void:
	var pair: Dictionary = arms.get(id, {})
	if pair.is_empty():
		return
	var show: bool = ads_root.visible
	pair["r"]["fore"].visible = show
	pair["r"]["upper"].visible = show
	pair["r"]["cuff"].visible = show
	pair["r"]["band"].visible = show
	pair["l"]["fore"].visible = show
	pair["l"]["upper"].visible = show
	pair["l"]["cuff"].visible = show
	pair["l"]["band"].visible = show
	if not show:
		return
	var aw := ads_eased()
	var shoulder_shift := Vector3(0.0, 0.015 * aw, -0.045 * aw)
	_update_arm(pair.r, shoulder_shift)
	_update_arm(pair.l, shoulder_shift)


func _update_arm(arm: Dictionary, shoulder_shift: Vector3) -> void:
	var fore: MeshInstance3D = arm["fore"]
	var upper: MeshInstance3D = arm["upper"]
	var cuff: MeshInstance3D = arm["cuff"]
	var band: MeshInstance3D = arm["band"]
	var rig: HandRig = arm["rig"]
	var wrist_world: Vector3 = rig.root.global_transform * Vector3(0.0, 0.004, 0.052)
	var wrist: Vector3 = sway_root.to_local(wrist_world)
	var S: Vector3 = (arm["shoulder"] as Vector3) + shoulder_shift
	var pole: Vector3 = arm["pole"]
	var d := wrist - S
	var dist := d.length()
	if dist < 0.02:
		return
	var dir := d / dist
	var l1 := 0.33
	var l2 := 0.32
	var total := l1 + l2
	if dist > total * 0.995:
		# first-person arms stretch slightly when the hand reaches far forward
		var k := (dist * 1.01) / total
		l1 *= k
		l2 *= k
		total = l1 + l2
	dist = clampf(dist, 0.05, total - 0.002)
	var a := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0001))
	var perp := pole - dir * pole.dot(dir)
	if perp.length_squared() < 1e-5:
		perp = Vector3.RIGHT
	perp = perp.normalized()
	var E := S + dir * a + perp * h
	_place_sleeve(fore, wrist, E, (E - wrist).length())
	_place_sleeve(upper, E, S, (S - E).length())
	_orient_fixed(cuff, wrist, E)
	_orient_fixed(band, wrist, E)


func _orient_fixed(node: MeshInstance3D, from: Vector3, to: Vector3) -> void:
	var dir := to - from
	if dir.length_squared() < 1e-8:
		return
	dir = dir.normalized()
	var z := -dir
	var x := Vector3.RIGHT - z * z.x
	if x.length_squared() < 0.01:
		x = Vector3.UP.cross(z)
	x = x.normalized()
	var y := z.cross(x).normalized()
	node.transform = Transform3D(Basis(x, y, z), from)


func _place_sleeve(node: MeshInstance3D, from: Vector3, to: Vector3, length: float) -> void:
	var dir := to - from
	if length < 0.005:
		node.visible = false
		return
	dir /= length
	var z := -dir
	var x := Vector3.RIGHT - z * z.x
	if x.length_squared() < 0.01:
		x = Vector3.UP.cross(z)
	x = x.normalized()
	var y := z.cross(x).normalized()
	var b := Basis(x, y, z) * Basis.from_scale(Vector3(1.0, 1.0, length))
	node.transform = Transform3D(b, from)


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
