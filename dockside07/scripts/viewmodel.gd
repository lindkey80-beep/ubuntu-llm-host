extends Node3D
## First-person weapon viewmodel for DOCKSIDE 07.
##
## The hands, arms, weapons, rig and all animation clips are Riposte: Frontline's
## own procedural models and choreography (MIT, Copyright (c) 2026 BenDBSS; see
## assets/models/LICENSE-RIPOSTE-MIT.txt), baked from Riposte's real JS into Godot
## Skeleton3D resources (res://assets/models/riposte_vm_<slot>.res and
## res://assets/animations/riposte_<slot>_anims.res; pipeline:
## tools/build_riposte_viewmodel.gd).
##
## Rendering uses a dedicated transparent SubViewport drawn in a CanvasLayer with
## layer = -1, so the world renders first, the viewmodel is composited in Riposte's
## own camera space (FOV 58 -> 44), and the screen-space scope overlay (layer 0)
## and HUD (layer 1) draw on top. The viewmodel world has its own Riposte
## lighting (hemisphere/ambient, sun, muzzle flash light) and never clips walls.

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

const FLASH_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, fog_disabled;

uniform sampler2D flash_tex : filter_linear, repeat_disable;
uniform vec2 uv_offset = vec2(0.0, 0.0);
uniform float fade = 1.0;
uniform float intensity = 2.1;

void fragment() {
	vec3 t = texture(flash_tex, UV * 0.5 + uv_offset).rgb;
	float lum = max(t.r, max(t.g, t.b));
	float shape = smoothstep(0.012, 0.34, lum);
	vec3 outer = vec3(1.0, 0.16, 0.012);
	vec3 mid = vec3(1.0, 0.46, 0.08);
	vec3 core = vec3(1.0, 0.92, 0.68);
	vec3 col = mix(outer, mid, smoothstep(0.12, 0.55, lum));
	col = mix(col, core, smoothstep(0.55, 0.97, lum));
	ALBEDO = col * intensity;
	ALPHA = clamp(shape * fade, 0.0, 1.0);
}
"""

const FLASH_GLOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, fog_disabled;

uniform float fade = 1.0;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float core = exp(-r * r * 20.0);
	float halo = exp(-r * r * 4.5) * 0.40;
	float alpha = clamp(core * 0.85 + halo, 0.0, 1.0) * fade;
	if (alpha < 0.002) {
		discard;
	}
	vec3 col = mix(vec3(1.0, 0.24, 0.02), vec3(1.0, 0.84, 0.45), core);
	ALBEDO = col * 1.8;
	ALPHA = alpha;
}
"""

const SMOKE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, fog_disabled;

uniform float opacity = 0.0;
uniform float seed = 0.0;
uniform vec3 smoke_tint : source_color = vec3(0.46, 0.46, 0.45);

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float ang = atan(p.y, p.x);
	// uneven billowing edge so the puff never reads as a quad
	float wob = 0.80 + 0.11 * sin(ang * 3.0 + seed * 9.0) + 0.06 * sin(ang * 5.0 - seed * 15.0);
	float body = 1.0 - smoothstep(wob * 0.18, wob, r);
	float wisp = 0.80 + 0.20 * sin(p.x * 8.0 + seed * 17.0) * sin(p.y * 7.0 - seed * 11.0 + p.x * 3.0);
	float alpha = body * wisp * opacity;
	if (alpha < 0.002) {
		discard;
	}
	float shade = clamp(0.94 - p.y * 0.10 + p.x * 0.05, 0.70, 1.08);
	ALBEDO = smoke_tint * shade;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""

const SMOKE_POOL := 18

const SLOT_BY_ID := {"pistol": "pistol", "ak47": "ak47", "sniper": "sniper"}
const ADS_TIME := {"pistol": 0.123, "ak47": 0.22, "sniper": 0.317}
const FOV_HIP := 58.0
const FOV_ADS := 44.0
const WALK_BLEND_SPEED := 5.6
const SPRINT_BLEND_SPEED := 7.7

var weapon := "pistol"
var ads_target := false
var ads_weight := 0.0
var team := "ALPHA"

var _layer: CanvasLayer
var _container: SubViewportContainer
var _viewport: SubViewport
var _world: Node3D
var _cam: Camera3D
var _sun: DirectionalLight3D
var _flash_light: OmniLight3D
var _rigs := {}
var _rig: Dictionary = {}
var _oneshot := ""
var _oneshot_is_fire := false
var _flash_t := 0.0
var _flash_t0 := 0.05
var _flash_energy := 0.0
var _flash_roll := 0.0
var _flash_root: Node3D
var _flash_scale := Vector3.ONE
var _flash_mat_f: ShaderMaterial
var _flash_mat_s: ShaderMaterial
var _flash_mat_glow: ShaderMaterial
var _smoke_root: Node3D
var _smoke_nodes: Array[MeshInstance3D] = []
var _smoke_mats: Array[ShaderMaterial] = []
var _smoke_state: Array[Dictionary] = []
var _smoke_pending := false
var _smoke_any := false
var _scope_layer: CanvasLayer
var _scope_rect: ColorRect
var _scope_mat: ShaderMaterial
var _scope_strength := 0.0
var _scope_kick := 0.0
var _aim_block := 0.0


func setup() -> void:
	# --- viewmodel rendering layer (below scope overlay layer=0 and HUD layer=1) ---
	_layer = CanvasLayer.new()
	_layer.name = "ViewmodelLayer"
	_layer.layer = -1
	add_child(_layer)
	_container = SubViewportContainer.new()
	_container.name = "ViewmodelViewport"
	_container.stretch = true
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_container.anchor_right = 1.0
	_container.anchor_bottom = 1.0
	_layer.add_child(_container)

	_viewport = SubViewport.new()
	_viewport.name = "Viewport"
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_viewport.scaling_3d_scale = get_viewport().scaling_3d_scale
	_viewport.handle_input_locally = false
	_viewport.size = Vector2i(1280, 720)
	_container.add_child(_viewport)

	_world = Node3D.new()
	_world.name = "World"
	_viewport.add_child(_world)

	_cam = Camera3D.new()
	_cam.name = "VmCamera"
	_cam.current = true
	_cam.fov = FOV_HIP
	_cam.near = 0.01
	_cam.far = 30.0
	_world.add_child(_cam)

	# Riposte vmScene lighting: hemi(0xc6d6f0, 0x6a5038, 0.75) + sun(0xffcf9a, 2.3) + flash point light + sky reflections
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#8a8c96")
	env.ambient_light_energy = 0.62
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("#8798b8")
	sky_mat.sky_horizon_color = Color("#b8c2cf")
	sky_mat.ground_bottom_color = Color("#5c4c3c")
	sky_mat.ground_horizon_color = Color("#8f7e6c")
	sky_mat.sun_angle_max = 0.0
	sky_mat.sun_curve = 0.0
	sky_mat.use_debanding = false
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = sky
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)

	_sun = DirectionalLight3D.new()
	_sun.name = "VmSun"
	_sun.light_color = Color("#ffcf9a")
	_sun.light_energy = 2.3
	_sun.shadow_enabled = false
	_world.add_child(_sun)
	var sun_dir := Vector3(-0.62, 0.34, 0.5).normalized()
	_sun.look_at_from_position(-sun_dir * 5.0, Vector3.ZERO, Vector3.UP)

	_flash_light = OmniLight3D.new()
	_flash_light.name = "VmFlashLight"
	_flash_light.light_color = Color("#ffa850")
	_flash_light.light_energy = 0.0
	_flash_light.omni_range = 3.0
	_flash_light.position = Vector3(0.1, 0.0, -0.9)
	_world.add_child(_flash_light)

	# muzzle flash (Riposte rosace + two crossed side tongues, additive)
	_flash_root = Node3D.new()
	_flash_root.name = "MuzzleFlash"
	_flash_root.visible = false
	_world.add_child(_flash_root)
	var tex_f := _load_tex("res://assets/textures/riposte_flashF.png")
	var tex_s := _load_tex("res://assets/textures/riposte_flashS.png")
	_flash_mat_f = _flash_material(tex_f)
	_flash_mat_s = _flash_material(tex_s)
	_flash_mat_glow = _flash_glow_material()
	var glow := MeshInstance3D.new()
	var qg := QuadMesh.new()
	qg.size = Vector2(0.30, 0.30)
	glow.mesh = qg
	glow.material_override = _flash_mat_glow
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	_flash_root.add_child(glow)
	var face := MeshInstance3D.new()
	var qf := QuadMesh.new()
	qf.size = Vector2(0.18, 0.18)
	face.mesh = qf
	face.material_override = _flash_mat_f
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	face.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	_flash_root.add_child(face)
	for i in 2:
		var side := MeshInstance3D.new()
		var qs := QuadMesh.new()
		qs.size = Vector2(0.17, 0.5)
		qs.center_offset = Vector3(0.0, 0.215, 0.0)
		side.mesh = qs
		side.material_override = _flash_mat_s
		side.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		side.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
		side.basis = Basis(Vector3(0, 0, 1), i * PI * 0.5) * Basis(Vector3(1, 0, 0), -PI * 0.5)
		_flash_root.add_child(side)

	_build_smoke()
	# rigs are loaded lazily on first use to keep startup memory low
	_build_scope_overlay()
	set_weapon("pistol", false)
	set_process(true)


func _load_tex(path: String) -> Texture2D:
	var t: Texture2D = load(path)
	if t != null:
		return t
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		return null
	return ImageTexture.create_from_image(img)


func _flash_material(tex: Texture2D) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = FLASH_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("flash_tex", tex)
	m.set_shader_parameter("fade", 0.0)
	return m


func _flash_glow_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = FLASH_GLOW_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("fade", 0.0)
	return m


func _build_smoke() -> void:
	_smoke_root = Node3D.new()
	_smoke_root.name = "MuzzleSmoke"
	_world.add_child(_smoke_root)
	var sh := Shader.new()
	sh.code = SMOKE_SHADER
	for i in SMOKE_POOL:
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(1.0, 1.0)
		mi.mesh = qm
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("opacity", 0.0)
		mat.set_shader_parameter("seed", float(i) * 0.371)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
		mi.visible = false
		_smoke_root.add_child(mi)
		_smoke_nodes.append(mi)
		_smoke_mats.append(mat)
		_smoke_state.append({"active": false})


func _spawn_smoke(pose: Transform3D) -> void:
	if _smoke_nodes.is_empty():
		return
	var fwd := -pose.basis.z.normalized()
	var right := pose.basis.x.normalized()
	var up := pose.basis.y.normalized()
	var count := 4
	var big := 1.0
	if weapon == "sniper":
		count = 6
		big = 1.32
	elif weapon == "pistol":
		count = 3
		big = 0.85
	var first := -1
	for k in count:
		var idx := -1
		for i in SMOKE_POOL:
			if not bool(_smoke_state[i].get("active", false)):
				idx = i
				break
		if idx < 0:
			# recycle the oldest puff
			var oldest := 0.0
			idx = 0
			for i in SMOKE_POOL:
				var ratio := float(_smoke_state[i]["age"]) / maxf(float(_smoke_state[i]["life"]), 0.001)
				if ratio > oldest:
					oldest = ratio
					idx = i
		var ang := randf() * TAU
		var radial := sqrt(randf()) * 0.018 * big
		var pos := pose.origin + fwd * randf_range(0.0, 0.055) + right * cos(ang) * radial + up * sin(ang) * radial
		var vel := fwd * randf_range(0.35, 1.15) + right * randf_range(-0.22, 0.22) + up * randf_range(0.02, 0.22)
		var life := randf_range(0.65, 1.15) * big
		var size0 := randf_range(0.09, 0.14) * big
		_smoke_state[idx] = {
			"active": true,
			"age": 0.0,
			"life": life,
			"pos": pos,
			"vel": vel,
			"size0": size0,
			"size1": size0 * randf_range(3.2, 5.0),
			"alpha": randf_range(0.34, 0.48),
			"rot": randf() * TAU,
			"rot_speed": randf_range(-0.9, 0.9),
			"seed": randf(),
			"drag": randf_range(1.5, 2.4),
			"rise": randf_range(0.05, 0.16),
		}
		_smoke_mats[idx].set_shader_parameter("seed", randf_range(0.05, 0.95))
		_smoke_mats[idx].set_shader_parameter("opacity", 0.0)
		_smoke_nodes[idx].visible = true
		if first < 0:
			first = idx
	_smoke_any = true


func _update_smoke(delta: float) -> void:
	if not _smoke_any:
		return
	var any_left := false
	for i in SMOKE_POOL:
		var st: Dictionary = _smoke_state[i]
		if not bool(st.get("active", false)):
			continue
		var age := float(st["age"]) + delta
		var life := float(st["life"])
		if age >= life:
			st["active"] = false
			_smoke_nodes[i].visible = false
			continue
		any_left = true
		st["age"] = age
		var vel: Vector3 = st["vel"]
		var target := Vector3(0.0, float(st["rise"]), 0.0)
		vel = vel.lerp(target, clampf(1.0 - exp(-float(st["drag"]) * delta), 0.0, 1.0))
		st["vel"] = vel
		var pos: Vector3 = st["pos"] + vel * delta
		st["pos"] = pos
		var rot := float(st["rot"]) + float(st["rot_speed"]) * delta
		st["rot"] = rot
		var t := age / life
		var grow := 1.0 - pow(1.0 - t, 2.0)
		var size := lerpf(float(st["size0"]), float(st["size1"]), grow)
		var op := float(st["alpha"]) * smoothstep(0.0, 0.07, t) * pow(1.0 - t, 1.35)
		var mi := _smoke_nodes[i]
		mi.position = pos
		mi.rotation = Vector3(0.0, 0.0, rot)
		mi.scale = Vector3(size, size, size)
		_smoke_mats[i].set_shader_parameter("opacity", clampf(op, 0.0, 1.0))
	_smoke_any = any_left


func _clear_smoke() -> void:
	for i in SMOKE_POOL:
		if bool(_smoke_state[i].get("active", false)):
			_smoke_state[i]["active"] = false
			_smoke_nodes[i].visible = false
	_smoke_any = false
	_smoke_pending = false


func _load_rig(id: String) -> void:
	var slot: String = SLOT_BY_ID.get(id, "pistol")
	var scene: PackedScene = load("res://assets/models/riposte_vm_%s.res" % slot)
	if scene == null:
		return
	var root: Node3D = scene.instantiate()
	root.name = "Rig_" + slot
	root.visible = false
	_world.add_child(root)
	var sk: Skeleton3D = root.get_node("Skeleton3D")
	var lib: AnimationLibrary = load("res://assets/animations/riposte_%s_anims.res" % slot)
	var ap := AnimationPlayer.new()
	ap.name = "AnimPlayer"
	ap.root_node = NodePath("..")
	root.add_child(ap)
	ap.add_animation_library("", lib)

	var bt := AnimationNodeBlendTree.new()
	var loco := AnimationNodeBlendSpace1D.new()
	loco.min_space = 0.0
	loco.max_space = SPRINT_BLEND_SPEED
	loco.snap = 0.05
	bt.add_node("loco", loco)
	var a_idle := _anim_node("idle")
	var a_walk := _anim_node("walk")
	var a_sprint := _anim_node("sprint")
	var a_ads := _anim_node("ads_idle")
	bt.add_node("a_idle", a_idle)
	bt.add_node("a_walk", a_walk)
	bt.add_node("a_sprint", a_sprint)
	bt.add_node("a_ads", a_ads)
	loco.add_blend_point(a_idle, 0.0, -1, &"idle")
	loco.add_blend_point(a_walk, WALK_BLEND_SPEED, -1, &"walk")
	loco.add_blend_point(a_sprint, SPRINT_BLEND_SPEED, -1, &"sprint")

	bt.add_node("blend_ads", AnimationNodeBlend2.new())
	bt.connect_node("blend_ads", 0, "loco")
	bt.connect_node("blend_ads", 1, "a_ads")

	var shot := _anim_node("idle")
	bt.add_node("a_shot", shot)
	var oneshot_node := AnimationNodeOneShot.new()
	oneshot_node.fadein_time = 0.07
	oneshot_node.fadeout_time = 0.16
	oneshot_node.mix_mode = AnimationNodeOneShot.MIX_MODE_BLEND
	bt.add_node("oneshot", oneshot_node)
	bt.connect_node("oneshot", 0, "blend_ads")
	bt.connect_node("oneshot", 1, "a_shot")

	var fire_node := _anim_node("fire")
	bt.add_node("a_fire", fire_node)
	var fire_oneshot := AnimationNodeOneShot.new()
	fire_oneshot.fadein_time = 0.0
	fire_oneshot.fadeout_time = 0.08
	fire_oneshot.mix_mode = AnimationNodeOneShot.MIX_MODE_BLEND
	bt.add_node("fire", fire_oneshot)
	bt.connect_node("fire", 0, "oneshot")
	bt.connect_node("fire", 1, "a_fire")
	bt.connect_node("output", 0, "fire")

	var tree := AnimationTree.new()
	tree.name = "AnimTree"
	tree.tree_root = bt
	tree.anim_player = NodePath("../AnimPlayer")
	root.add_child(tree)
	tree.active = false
	tree.set("parameters/blend_ads/blend_amount", 0.0)
	tree.set("parameters/loco/blend_position", 0.0)
	tree.set("parameters/oneshot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
	tree.set("parameters/fire/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)

	_rigs[id] = {
		"root": root, "sk": sk, "tree": tree, "bt": bt, "ap": ap, "lib": lib,
		"shot_node": shot, "fire_node": fire_node,
		"oneshot_node": oneshot_node, "fire_oneshot": fire_oneshot,
		"muzzle_bone": int(root.get_meta("muzzle_bone", 0)),
		"muzzle_pos": Vector3.ZERO,
	}


func _anim_node(clip: String) -> AnimationNodeAnimation:
	var n := AnimationNodeAnimation.new()
	n.animation = StringName(clip)
	return n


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
	_scope_rect.anchor_right = 1.0
	_scope_rect.anchor_bottom = 1.0
	_scope_rect.offset_left = 0.0
	_scope_rect.offset_top = 0.0
	_scope_rect.offset_right = 0.0
	_scope_rect.offset_bottom = 0.0


func set_team(t: String) -> void:
	team = t


func set_weapon(id: String, animate := true) -> void:
	if not SLOT_BY_ID.has(id):
		return
	if not _rigs.has(id):
		_load_rig(id)
	if not _rigs.has(id):
		return
	var changed := id != weapon
	weapon = id
	if _rig.has("root"):
		var old_root: Node3D = _rig["root"]
		old_root.visible = false
		var old_tree: AnimationTree = _rig["tree"]
		old_tree.active = false
	_rig = _rigs[id]
	var root: Node3D = _rig["root"]
	root.visible = true
	var tree: AnimationTree = _rig["tree"]
	tree.active = is_visible_in_tree()
	_oneshot = ""
	_aim_block = 0.0
	ads_weight = 0.0
	_flash_t = 0.0
	if animate and changed:
		play_draw()
	elif animate:
		play_draw()
	else:
		# reset to idle pose
		tree.set("parameters/oneshot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
		tree.set("parameters/fire/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_ABORT)
		tree.set("parameters/loco/blend_position", 0.0)
		tree.set("parameters/blend_ads/blend_amount", 0.0)
		tree.advance(0.0)


func ads_eased() -> float:
	return smoothstep(0.0, 1.0, ads_weight)


func add_look(_amount: Vector2) -> void:
	pass


func kick(_strength: float) -> void:
	# Recoil is baked into the Riposte fire / ads_fire clips.
	pass


func trigger_flash() -> void:
	_flash_t0 = 0.075 if weapon == "sniper" else 0.06
	_flash_t = _flash_t0
	_flash_energy = 5.2
	_flash_roll = randf() * TAU
	var fs := randf_range(0.85, 1.15)
	_flash_scale = Vector3(fs, fs, fs * randf_range(0.85, 1.25))
	if _flash_mat_f:
		_flash_mat_f.set_shader_parameter("uv_offset", Vector2(float(randi() % 2) * 0.5, float(randi() % 2) * 0.5))
		_flash_mat_f.set_shader_parameter("fade", 1.0)
	if _flash_mat_s:
		var side_col := float(randi() % 2) * 0.5
		_flash_mat_s.set_shader_parameter("uv_offset", Vector2(side_col, float(randi() % 2) * 0.5))
		_flash_mat_s.set_shader_parameter("fade", 1.0)
	if _flash_mat_glow:
		_flash_mat_glow.set_shader_parameter("fade", 1.0)
	_flash_root.visible = true
	_smoke_pending = true


func muzzle_position() -> Vector3:
	if _rig.is_empty():
		return global_position
	var sk: Skeleton3D = _rig["sk"]
	sk.force_update_all_bone_transforms()
	var mz: Vector3 = sk.get_bone_global_pose(int(_rig["muzzle_bone"])).origin
	_rig["muzzle_pos"] = mz
	return global_transform * mz


func is_reloading() -> bool:
	return _oneshot == "reload" or _oneshot == "reload_empty"


func play_fire() -> void:
	if _rig.is_empty():
		return
	var tree: AnimationTree = _rig["tree"]
	if weapon == "sniper":
		_scope_kick = 1.0
		_start_oneshot("bolt_cycle", 0.04, 0.14, 0.05)
		return
	var clip := "ads_fire" if ads_weight > 0.5 else "fire"
	var node: AnimationNodeAnimation = _rig["fire_node"]
	node.animation = StringName(clip)
	var fo: AnimationNodeOneShot = _rig["fire_oneshot"]
	fo.fadein_time = 0.0
	fo.fadeout_time = 0.08
	tree.set("parameters/fire/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	_oneshot_is_fire = true


func play_reload(empty := false) -> void:
	if _rig.is_empty():
		return
	var clip := "reload_empty" if empty else "reload"
	_start_oneshot(clip, 0.08, 0.2, 0.05)


func play_draw() -> void:
	if _rig.is_empty():
		return
	_start_oneshot("draw", 0.05, 0.16, 0.03)


func _start_oneshot(clip: String, fade_in: float, fade_out: float, fade_speed: float) -> void:
	var tree: AnimationTree = _rig["tree"]
	var lib: AnimationLibrary = _rig["lib"]
	if not lib.has_animation(clip):
		return
	var node: AnimationNodeAnimation = _rig["shot_node"]
	node.animation = StringName(clip)
	var osn: AnimationNodeOneShot = _rig["oneshot_node"]
	osn.fadein_time = fade_in
	osn.fadeout_time = fade_out
	tree.set("parameters/oneshot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
	_oneshot = clip
	_oneshot_is_fire = false
	var dur: float = lib.get_animation(clip).length
	_aim_block = maxf(dur * 0.85, 0.12) if (clip == "reload" or clip == "reload_empty" or clip == "bolt_cycle") else dur * 0.6


func _process(delta: float) -> void:
	var shown := is_visible_in_tree()
	if _container:
		_container.visible = shown
	if not shown:
		if _viewport and _viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED:
			_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if _scope_layer:
			_scope_layer.visible = false
		if _rig.has("tree") and (_rig["tree"] as AnimationTree).active:
			(_rig["tree"] as AnimationTree).active = false
		if _smoke_any or _smoke_pending:
			_clear_smoke()
		return
	if _viewport:
		if _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		var ws := get_viewport().scaling_3d_scale
		if not is_equal_approx(_viewport.scaling_3d_scale, ws):
			_viewport.scaling_3d_scale = ws
	if _rig.is_empty():
		return
	var active_tree: AnimationTree = _rig["tree"]
	if not active_tree.active:
		active_tree.active = true

	# one-shot timers (reload / draw / bolt_reload) keep ADS out until done
	if _aim_block > 0.0:
		_aim_block = maxf(_aim_block - delta, 0.0)
		if _aim_block <= 0.0:
			_oneshot = ""

	# ADS blend (Riposte damp(ads, target, 1/adsTime*2.2, dt))
	var ads_goal := 1.0 if (ads_target and _aim_block <= 0.0) else 0.0
	var ads_time: float = ADS_TIME.get(weapon, 0.22)
	var lam := (1.0 / maxf(ads_time, 0.05)) * 2.2
	ads_weight = lerpf(ads_weight, ads_goal, 1.0 - exp(-lam * delta))
	if absf(ads_weight - ads_goal) < 0.0008:
		ads_weight = ads_goal
	var ads_s := smoothstep(0.0, 1.0, ads_weight)
	var tree: AnimationTree = _rig["tree"]
	tree.set("parameters/blend_ads/blend_amount", ads_s)
	_cam.fov = lerpf(FOV_HIP, FOV_ADS, ads_s)

	# scope overlay
	_scope_strength = smoothstep(0.35, 0.97, ads_s) if weapon == "sniper" else 0.0
	_scope_layer.visible = _scope_strength > 0.004
	if _scope_strength > 0.004:
		_scope_mat.set_shader_parameter("strength", _scope_strength)
		_scope_mat.set_shader_parameter("kick", _scope_kick)
	_scope_kick = maxf(_scope_kick - delta * 6.0, 0.0)

	# muzzle flash + muzzle bone tracking (only sample the skeleton while the flash is live)
	# clamp the flash clock so a shot still shows at least a frame on slow/software renderers
	_flash_t = maxf(_flash_t - minf(delta, 0.03), 0.0)
	var flash_on := _flash_t > 0.0
	_flash_root.visible = flash_on
	if flash_on:
		var sk: Skeleton3D = _rig["sk"]
		sk.force_update_all_bone_transforms()
		var pose := sk.get_bone_global_pose(int(_rig["muzzle_bone"]))
		_rig["muzzle_pos"] = pose.origin
		if _smoke_pending:
			_smoke_pending = false
			_spawn_smoke(pose)
		_flash_root.transform = pose
		_flash_root.rotate_object_local(Vector3(0, 0, 1), _flash_roll)
		var k := smoothstep(0.0, 0.55, _flash_t / maxf(_flash_t0, 0.001))
		_flash_mat_f.set_shader_parameter("fade", k)
		_flash_mat_s.set_shader_parameter("fade", k)
		_flash_mat_glow.set_shader_parameter("fade", k)
		var grow := 0.92 + 0.16 * k
		_flash_root.scale = _flash_scale * grow
		_flash_light.position = pose.origin
	else:
		_smoke_pending = false
	_update_smoke(delta)
	_flash_energy = maxf(_flash_energy - delta * 90.0, 0.0)
	_flash_light.light_energy = _flash_energy


func update(delta: float, speed: float, grounded: bool) -> void:
	if _rig.is_empty():
		return
	# locomotion blend speed (grounded Running character speed: 0 idle, 5.6 walk, 7.7 sprint)
	var bs := clampf(speed, 0.0, SPRINT_BLEND_SPEED) if grounded else 0.0
	var tree: AnimationTree = _rig["tree"]
	tree.set("parameters/loco/blend_position", bs)
	# swap the fire clip if ADS state changed right before firing
	if _oneshot_is_fire:
		var node: AnimationNodeAnimation = _rig["fire_node"]
		var want := "ads_fire" if ads_weight > 0.5 else "fire"
		if node.animation != StringName(want):
			node.animation = StringName(want)
		