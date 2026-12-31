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
uniform float flash = 0.0;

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
	// muzzle blast glare on the glass during a scoped shot
	float sf = clamp(flash, 0.0, 1.0);
	float glare = (exp(-rr * rr * 2.6) * 0.62 + smoothstep(0.55, 1.0, rr) * 0.38) * sf;
	glass += vec3(1.0, 0.72, 0.38) * glare;
	vec3 out_col = mix(housing, glass, inside);
	COLOR = vec4(out_col, 1.0);
}
"""

const FLASH_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, fog_disabled;

uniform sampler2D flash_tex : filter_linear, repeat_disable;
uniform vec2 uv_offset = vec2(0.0, 0.0);
uniform float fade = 1.0;
uniform float intensity = 1.9;
uniform float softness = 0.34;

void fragment() {
	vec3 t = texture(flash_tex, uv_offset + UV * 0.5).rgb;
	float lum = max(t.r, max(t.g, t.b));
	// additive only: soft wide fringe, hot white core, never an opaque card
	float shape = smoothstep(0.015, softness, lum);
	shape = pow(shape, 1.35);
	vec3 outer = vec3(1.0, 0.16, 0.015);
	vec3 mid = vec3(1.0, 0.52, 0.10);
	vec3 core = vec3(1.0, 0.95, 0.80);
	vec3 col = mix(outer, mid, smoothstep(0.08, 0.50, lum));
	col = mix(col, core, smoothstep(0.50, 0.98, lum));
	ALBEDO = col * intensity;
	ALPHA = clamp(shape * fade, 0.0, 1.0);
}
"""

const FLASH_GLOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, fog_disabled;

uniform float fade = 1.0;
uniform float intensity = 1.15;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float edge = 1.0 - smoothstep(0.62, 1.0, r);
	float core = exp(-r * r * 27.0);
	float halo = exp(-r * r * 5.5) * 0.42;
	float a = (core * 0.9 + halo) * edge * fade;
	vec3 hot = vec3(1.0, 0.96, 0.82);
	vec3 warm = vec3(1.0, 0.40, 0.05);
	vec3 col = mix(warm, hot, clamp(core * 1.4, 0.0, 1.0));
	ALBEDO = col * intensity;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""

const FLASH_PLUME_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, fog_disabled;

uniform float fade = 1.0;
uniform float seed = 0.0;
uniform float intensity = 1.7;

void fragment() {
	float u = UV.x * 2.0 - 1.0;
	float v = 1.0 - UV.y;
	float width = mix(0.78, 0.05, pow(v, 0.75));
	float lat = abs(u) / max(width, 0.001);
	float body = max(0.0, 1.0 - lat * lat);
	body *= body;
	float wobble = 0.72 + 0.28 * sin(v * 17.0 + seed * 23.0 + u * 5.0) * sin(v * 9.0 - seed * 11.0);
	float along = smoothstep(0.0, 0.05, v) * pow(max(0.0, 1.0 - v), 1.35) * wobble;
	float a = clamp(body * along * fade, 0.0, 1.0);
	if (a < 0.003) {
		discard;
	}
	vec3 outer = vec3(1.0, 0.22, 0.02);
	vec3 mid = vec3(1.0, 0.60, 0.14);
	vec3 core = vec3(1.0, 0.95, 0.78);
	float heat = clamp((1.0 - v * 1.6) * body, 0.0, 1.0);
	vec3 col = mix(outer, mid, clamp(body * 1.3, 0.0, 1.0));
	col = mix(col, core, clamp(heat * 1.4, 0.0, 1.0));
	ALBEDO = col * intensity;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""

const SPARK_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, fog_disabled;

uniform float fade = 1.0;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r2 = dot(p, p);
	float a = exp(-r2 * 9.0) * fade;
	a *= 1.0 - smoothstep(0.55, 1.0, sqrt(r2));
	if (a < 0.004) {
		discard;
	}
	vec3 col = mix(vec3(1.0, 0.32, 0.04), vec3(1.0, 0.88, 0.55), a);
	ALBEDO = col * 2.2;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""

const SMOKE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, fog_disabled;

uniform float opacity = 0.0;
uniform float seed = 0.0;
uniform float warmth = 0.0;
uniform vec3 smoke_tint : source_color = vec3(0.56, 0.56, 0.55);

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	for (int i = 0; i < 3; i++) {
		v += amp * vnoise(p);
		p = p * 2.03 + vec2(17.3, 9.1);
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	vec2 warp = vec2(fbm(p * 1.7 + seed * 23.0), fbm(p * 1.7 + seed * 41.0 + vec2(5.7, 2.3))) - 0.5;
	vec2 q = p + warp * 0.46;
	float rr = length(q);
	float ang = atan(q.y, q.x);
	// irregular billowing silhouette
	float lobes = 0.86 + 0.10 * sin(ang * 3.0 + seed * 17.0) + 0.06 * sin(ang * 5.0 - seed * 29.0);
	float body = 1.0 - smoothstep(lobes * 0.22, lobes, rr);
	// wispy internal detail and eroded edges
	float n = fbm(q * 2.4 + vec2(seed * 13.0, seed * 7.0));
	float wisp = smoothstep(0.20, 0.82, n + body * 0.35);
	float density = body * mix(0.32, 1.0, wisp);
	float a = clamp(density * opacity, 0.0, 1.0);
	// guarantee nothing is ever drawn at the card border
	a *= 1.0 - smoothstep(0.78, 1.0, r);
	if (a < 0.004) {
		discard;
	}
	float shade = clamp(0.86 - p.y * 0.14 - p.x * 0.10 + (n - 0.5) * 0.24, 0.62, 1.14);
	vec3 base = smoke_tint * shade;
	base = mix(base, base * vec3(1.28, 0.94, 0.68) + vec3(0.08, 0.035, 0.0), clamp(warmth, 0.0, 1.0) * 0.6);
	ALBEDO = base;
	ALPHA = a;
}
"""

const SMOKE_POOL := 24
const SPARK_POOL := 24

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
var _flash_billboard: Node3D
var _flash_scale := Vector3.ONE
var _flash_mat_f: ShaderMaterial
var _flash_mat_s: ShaderMaterial
var _flash_mat_glow: ShaderMaterial
var _flash_mat_plume: ShaderMaterial
var _smoke_root: Node3D
var _smoke_nodes: Array[MeshInstance3D] = []
var _smoke_mats: Array[ShaderMaterial] = []
var _smoke_state: Array[Dictionary] = []
var _smoke_pending := false
var _smoke_any := false
var _spark_root: Node3D
var _spark_nodes: Array[MeshInstance3D] = []
var _spark_mats: Array[ShaderMaterial] = []
var _spark_state: Array[Dictionary] = []
var _spark_any := false
var _scope_layer: CanvasLayer
var _scope_rect: ColorRect
var _scope_mat: ShaderMaterial
var _scope_strength := 0.0
var _scope_kick := 0.0
var _scope_flash := 0.0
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

	# muzzle flash: camera-facing additive stars/halo + crossed forward flame plumes
	_flash_root = Node3D.new()
	_flash_root.name = "MuzzleFlash"
	_flash_root.visible = false
	_world.add_child(_flash_root)
	_flash_billboard = Node3D.new()
	_flash_billboard.name = "MuzzleFlashBillboard"
	_flash_billboard.visible = false
	_world.add_child(_flash_billboard)
	var tex_f := _load_tex("res://assets/textures/riposte_flashF.png")
	var tex_s := _load_tex("res://assets/textures/riposte_flashS.png")
	_flash_mat_f = _flash_material(tex_f)
	_flash_mat_s = _flash_material(tex_s)
	_flash_mat_glow = _flash_glow_material()
	_flash_mat_plume = _flash_plume_material()
	var glow := MeshInstance3D.new()
	var qg := QuadMesh.new()
	qg.size = Vector2(0.34, 0.34)
	glow.mesh = qg
	glow.material_override = _flash_mat_glow
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	_flash_billboard.add_child(glow)
	var face := MeshInstance3D.new()
	var qf := QuadMesh.new()
	qf.size = Vector2(0.20, 0.20)
	face.mesh = qf
	face.material_override = _flash_mat_f
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	face.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	_flash_billboard.add_child(face)
	var face2 := MeshInstance3D.new()
	var qf2 := QuadMesh.new()
	qf2.size = Vector2(0.145, 0.145)
	face2.mesh = qf2
	face2.material_override = _flash_mat_s
	face2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	face2.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	_flash_billboard.add_child(face2)
	for i in 2:
		var plume := MeshInstance3D.new()
		var qp := QuadMesh.new()
		qp.size = Vector2(0.19, 0.52)
		qp.center_offset = Vector3(0.0, 0.26, 0.0)
		plume.mesh = qp
		plume.material_override = _flash_mat_plume
		plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plume.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
		plume.basis = Basis(Vector3(0, 0, 1), i * PI * 0.5) * Basis(Vector3(1, 0, 0), -PI * 0.5)
		_flash_root.add_child(plume)

	_build_smoke()
	_build_sparks()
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


func _flash_plume_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = FLASH_PLUME_SHADER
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
		mat.set_shader_parameter("warmth", 0.0)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
		mi.visible = false
		_smoke_root.add_child(mi)
		_smoke_nodes.append(mi)
		_smoke_mats.append(mat)
		_smoke_state.append({"active": false})


func _build_sparks() -> void:
	_spark_root = Node3D.new()
	_spark_root.name = "MuzzleSparks"
	_world.add_child(_spark_root)
	var sh := Shader.new()
	sh.code = SPARK_SHADER
	for i in SPARK_POOL:
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(1.0, 1.0)
		mi.mesh = qm
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("fade", 0.0)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
		mi.visible = false
		_spark_root.add_child(mi)
		_spark_nodes.append(mi)
		_spark_mats.append(mat)
		_spark_state.append({"active": false})


func _spawn_smoke(pose: Transform3D) -> void:
	if _smoke_nodes.is_empty():
		return
	var fwd := -pose.basis.z.normalized()
	var right := pose.basis.x.normalized()
	var up := pose.basis.y.normalized()
	var count := 3
	var big := 1.0
	var life_lo := 0.50
	var life_hi := 0.95
	if weapon == "sniper":
		count = 5
		big = 1.35
		life_lo = 0.85
		life_hi = 1.55
	elif weapon == "pistol":
		count = 2
		big = 0.82
		life_lo = 0.38
		life_hi = 0.75
	# keep smoke compact and unobtrusive while aiming down sights
	var ads_fx := ads_eased()
	big *= lerpf(1.0, 0.48, ads_fx)
	var alpha_mul := lerpf(1.0, 0.72, ads_fx)
	for k in count:
		var idx := -1
		for i in SMOKE_POOL:
			if not bool(_smoke_state[i].get("active", false)):
				idx = i
				break
		if idx < 0:
			# recycle the oldest puff
			var oldest := -1.0
			idx = 0
			for i in SMOKE_POOL:
				var ratio := float(_smoke_state[i]["age"]) / maxf(float(_smoke_state[i]["life"]), 0.001)
				if ratio > oldest:
					oldest = ratio
					idx = i
		var ang := randf() * TAU
		var radial := sqrt(randf()) * 0.014 * big
		var pos := pose.origin + fwd * randf_range(0.015, 0.06) + right * cos(ang) * radial + up * sin(ang) * radial
		var vel := fwd * randf_range(0.55, 1.70) * big + right * randf_range(-0.28, 0.28) + up * randf_range(0.02, 0.24)
		var life := randf_range(life_lo, life_hi)
		var size0 := randf_range(0.055, 0.10) * big
		_smoke_state[idx] = {
			"active": true,
			"age": 0.0,
			"life": life,
			"pos": pos,
			"vel": vel,
			"size0": size0,
			"size1": size0 * randf_range(3.6, 5.4),
			"alpha": randf_range(0.38, 0.54) * alpha_mul,
			"rot": randf() * TAU,
			"rot_speed": randf_range(-0.8, 0.8),
			"seed": randf(),
			"drag": randf_range(1.8, 2.8),
			"rise": randf_range(0.10, 0.24),
		}
		_smoke_mats[idx].set_shader_parameter("seed", randf_range(0.05, 0.95))
		_smoke_mats[idx].set_shader_parameter("warmth", 1.0)
		_smoke_mats[idx].set_shader_parameter("opacity", 0.0)
		_smoke_nodes[idx].visible = true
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
		var op := float(st["alpha"]) * smoothstep(0.0, 0.07, age) * pow(1.0 - t, 1.25)
		var mi := _smoke_nodes[i]
		mi.position = pos
		mi.rotation = Vector3(0.0, 0.0, rot)
		mi.scale = Vector3(size, size, size)
		_smoke_mats[i].set_shader_parameter("opacity", clampf(op, 0.0, 1.0))
		_smoke_mats[i].set_shader_parameter("warmth", clampf(1.0 - age / 0.09, 0.0, 1.0))
	_smoke_any = any_left


func _spawn_sparks(pose: Transform3D) -> void:
	if _spark_nodes.is_empty():
		return
	var fwd := -pose.basis.z.normalized()
	var right := pose.basis.x.normalized()
	var up := pose.basis.y.normalized()
	var count := 4
	if weapon == "sniper":
		count = 10
	elif weapon == "ak47":
		count = 7
	for k in count:
		var idx := -1
		for i in SPARK_POOL:
			if not bool(_spark_state[i].get("active", false)):
				idx = i
				break
		if idx < 0:
			var oldest := -1.0
			idx = 0
			for i in SPARK_POOL:
				var ratio := float(_spark_state[i]["age"]) / maxf(float(_spark_state[i]["life"]), 0.001)
				if ratio > oldest:
					oldest = ratio
					idx = i
		var ang := randf() * TAU
		var radial := sqrt(randf()) * 0.012
		var pos := pose.origin + fwd * randf_range(0.0, 0.04) + right * cos(ang) * radial + up * sin(ang) * radial
		var vel := fwd * randf_range(1.6, 5.5) + right * randf_range(-1.3, 1.3) + up * randf_range(-0.35, 1.35)
		_spark_state[idx] = {
			"active": true,
			"age": 0.0,
			"life": randf_range(0.14, 0.42),
			"pos": pos,
			"vel": vel,
			"size": randf_range(0.007, 0.016),
			"drag": randf_range(1.2, 2.8),
		}
		_spark_mats[idx].set_shader_parameter("fade", 0.0)
		_spark_nodes[idx].visible = true
	_spark_any = true


func _update_sparks(delta: float) -> void:
	if not _spark_any:
		return
	var any_left := false
	for i in SPARK_POOL:
		var st: Dictionary = _spark_state[i]
		if not bool(st.get("active", false)):
			continue
		var age := float(st["age"]) + delta
		var life := float(st["life"])
		if age >= life:
			st["active"] = false
			_spark_nodes[i].visible = false
			continue
		any_left = true
		st["age"] = age
		var vel: Vector3 = st["vel"]
		vel.y -= 5.5 * delta
		vel = vel.lerp(Vector3.ZERO, clampf(1.0 - exp(-float(st["drag"]) * delta), 0.0, 1.0))
		st["vel"] = vel
		var pos: Vector3 = st["pos"] + vel * delta
		st["pos"] = pos
		var t := age / life
		var fade := smoothstep(0.0, 0.03, age) * pow(1.0 - t, 1.4)
		var size := float(st["size"]) * (1.0 - 0.35 * t)
		var mi := _spark_nodes[i]
		var flat := Vector2(vel.x, vel.y)
		var rot := atan2(flat.y, flat.x) if flat.length_squared() > 0.0001 else 0.0
		var stretch := 1.4 + clampf(flat.length() * 0.65, 0.0, 3.0)
		mi.position = pos
		mi.rotation = Vector3(0.0, 0.0, rot)
		mi.scale = Vector3(size * stretch, size * 0.8, 1.0)
		_spark_mats[i].set_shader_parameter("fade", clampf(fade * 1.5, 0.0, 1.0))
	_spark_any = any_left


func _clear_smoke() -> void:
	for i in SMOKE_POOL:
		if bool(_smoke_state[i].get("active", false)):
			_smoke_state[i]["active"] = false
			_smoke_nodes[i].visible = false
	_smoke_any = false
	_smoke_pending = false
	for i in SPARK_POOL:
		if bool(_spark_state[i].get("active", false)):
			_spark_state[i]["active"] = false
			_spark_nodes[i].visible = false
			_spark_mats[i].set_shader_parameter("fade", 0.0)
	_spark_any = false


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

	if id == "ak47":
		_install_loaf_ak(root, sk)

	_rigs[id] = {
		"root": root, "sk": sk, "tree": tree, "bt": bt, "ap": ap, "lib": lib,
		"shot_node": shot, "fire_node": fire_node,
		"oneshot_node": oneshot_node, "fire_oneshot": fire_oneshot,
		"muzzle_bone": int(root.get_meta("muzzle_bone", 0)),
		"muzzle_pos": Vector3.ZERO,
	}


func _install_loaf_ak(root: Node3D, sk: Skeleton3D) -> void:
	# Replace the blocky baked AK-47 mesh with the CC0 OpenGameArt "AK" by
	# loafbrr_1: res://assets/models/ak47_loaf_body.res (rifle) plus a
	# separate res://assets/models/ak47_loaf_mag.res magazine driven by the
	# Riposte reload bones (b50 seated, b51 spare in hand, b54 ejected/dropped).
	var body: Mesh = load("res://assets/models/ak47_loaf_body.res")
	var mag: Mesh = load("res://assets/models/ak47_loaf_mag.res")
	if body == null or mag == null:
		return
	# Hide the baked Riposte AK rifle (mesh_9..12) and every baked magazine /
	# loose round duplicate (mesh_13..42).
	for i in range(9, 43):
		var old := root.get_node_or_null("mesh_%d" % i)
		if old is MeshInstance3D:
			(old as MeshInstance3D).visible = false
	# Rifle body follows the Riposte rifle holder bone.
	var body_attach := BoneAttachment3D.new()
	body_attach.name = "AK47LoafBodyAttach"
	sk.add_child(body_attach)
	body_attach.set_bone_name("b47")
	var body_mi := MeshInstance3D.new()
	body_mi.name = "AK47LoafBody"
	body_mi.mesh = body
	body_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body_mi.custom_aabb = AABB(Vector3(-1.5, -1.5, -1.5), Vector3(3, 3, 3))
	body_attach.add_child(body_mi)
	# Separate magazine copies driven by the Riposte reload choreography.
	# The mesh is authored in rifle gun space; the magazine bone idle pose is
	# offset by (0, -0.01, -0.139), so offset the child back in bone space.
	var mag_offset := Vector3(0.0, 0.01, 0.139)
	for spec in [
		["b50", "AK47LoafMagazine"],
		["b51", "AK47LoafSpareMagazine"],
		["b54", "AK47LoafDroppedMagazine"],
	]:
		var attach := BoneAttachment3D.new()
		attach.name = str(spec[1]) + "Attach"
		sk.add_child(attach)
		attach.set_bone_name(str(spec[0]))
		var mi := MeshInstance3D.new()
		mi.name = str(spec[1])
		mi.mesh = mag
		mi.position = mag_offset
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-1.5, -1.5, -1.5), Vector3(3, 3, 3))
		attach.add_child(mi)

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
	_scope_mat.set_shader_parameter("flash", 0.0)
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
	var base := 1.0
	_flash_t0 = 0.06
	_flash_energy = 5.6
	if weapon == "sniper":
		base = 1.38
		_flash_t0 = 0.09
		_flash_energy = 7.6
	elif weapon == "pistol":
		base = 0.78
		_flash_t0 = 0.05
		_flash_energy = 4.6
	_flash_t = _flash_t0
	_flash_roll = randf() * TAU
	var fs := base * randf_range(0.86, 1.16)
	_flash_scale = Vector3(fs, fs, fs * randf_range(0.90, 1.25))
	if _flash_mat_f:
		_flash_mat_f.set_shader_parameter("uv_offset", Vector2(float(randi() % 2) * 0.5, float(randi() % 2) * 0.5))
		_flash_mat_f.set_shader_parameter("fade", 1.0)
	if _flash_mat_s:
		_flash_mat_s.set_shader_parameter("uv_offset", Vector2(float(randi() % 2) * 0.5, float(randi() % 2) * 0.5))
		_flash_mat_s.set_shader_parameter("fade", 1.0)
	if _flash_mat_glow:
		_flash_mat_glow.set_shader_parameter("fade", 1.0)
	if _flash_mat_plume:
		_flash_mat_plume.set_shader_parameter("seed", randf())
		_flash_mat_plume.set_shader_parameter("fade", 1.0)
	_flash_root.visible = true
	_flash_billboard.visible = true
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
		_scope_flash = 1.0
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
		if _flash_root:
			_flash_root.visible = false
		if _flash_billboard:
			_flash_billboard.visible = false
		if _flash_light:
			_flash_light.light_energy = 0.0
		_flash_energy = 0.0
		_flash_t = 0.0
		if _smoke_any or _spark_any or _smoke_pending:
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
		_scope_mat.set_shader_parameter("flash", _scope_flash)
	_scope_kick = maxf(_scope_kick - delta * 6.0, 0.0)
	_scope_flash = maxf(_scope_flash - delta * 8.5, 0.0)

	# muzzle flash + muzzle bone tracking (only sample the skeleton while the flash is live)
	# clamp the flash clock so a shot still shows at least a frame on slow/software renderers
	_flash_t = maxf(_flash_t - minf(delta, 0.03), 0.0)
	var scoped_hide := weapon == "sniper" and _scope_strength > 0.55
	if scoped_hide:
		_flash_t = 0.0
		_smoke_pending = false
		if _smoke_any or _spark_any:
			_clear_smoke()
	var flash_on := _flash_t > 0.0 and not scoped_hide
	_flash_root.visible = flash_on
	_flash_billboard.visible = flash_on
	if flash_on:
		var sk: Skeleton3D = _rig["sk"]
		sk.force_update_all_bone_transforms()
		var pose := sk.get_bone_global_pose(int(_rig["muzzle_bone"]))
		_rig["muzzle_pos"] = pose.origin
		# While aiming down sights the bore/muzzle sits behind the receiver and
		# gets occluded by depth testing. Raise the FX to the visible front-sight
		# / barrel tip so the blast reads at the muzzle instead of peeking through
		# the sight notch.
		var fx_origin := pose.origin
		var ads_fx_now := ads_eased()
		if weapon == "ak47":
			fx_origin.y += 0.062 * ads_fx_now
		elif weapon == "pistol":
			fx_origin.y += 0.016 * ads_fx_now
		var fx_pose := Transform3D(pose.basis.orthonormalized(), fx_origin)
		if _smoke_pending:
			_smoke_pending = false
			_spawn_smoke(fx_pose)
			_spawn_sparks(fx_pose)
		var ratio := clampf(_flash_t / maxf(_flash_t0, 0.001), 0.0, 1.0)
		var k := smoothstep(0.0, 0.70, ratio)
		var grow := 1.0 + 0.22 * (1.0 - ratio)
		var fx_ads := lerpf(1.0, 0.42, ads_eased())
		var scale_now := _flash_scale * grow * fx_ads
		_flash_root.transform = fx_pose
		_flash_root.rotate_object_local(Vector3(0, 0, 1), _flash_roll)
		_flash_root.scale = scale_now
		var cam_basis := Basis(Vector3(0, 0, 1), _flash_roll) * Basis.from_scale(scale_now)
		_flash_billboard.transform = Transform3D(cam_basis, fx_origin - fx_pose.basis.z * 0.035)
		_flash_mat_f.set_shader_parameter("fade", k)
		_flash_mat_s.set_shader_parameter("fade", k * 0.8)
		_flash_mat_glow.set_shader_parameter("fade", k)
		_flash_mat_plume.set_shader_parameter("fade", k)
		_flash_light.position = fx_origin + fx_pose.basis.z * 0.10 + fx_pose.basis.y * 0.03
	else:
		_smoke_pending = false
	_update_smoke(delta)
	_update_sparks(delta)
	_flash_energy = maxf(_flash_energy - delta * 90.0, 0.0)
	_flash_light.light_energy = 0.0 if scoped_hide else _flash_energy * lerpf(1.0, 0.35, ads_eased())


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
		