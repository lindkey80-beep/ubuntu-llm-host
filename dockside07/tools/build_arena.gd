extends SceneTree
## DOCKSIDE 07 — procedural arena generator.
## Build:  godot --headless --path . --script res://tools/build_arena.gd
## (run `godot --headless --path . --import` first so the textures exist)
##
## Output: assets/meshes/arena_mesh.res + scenes/arena.tscn
## The arena is authored into /tmp/opencode/arena_parts/*.gd and concatenated
## into this file. Edit the part files (or this file) and rebuild.

const TEX := "res://assets/textures/"
const MESH_OUT := "res://assets/meshes/arena_mesh.res"
const SCENE_OUT := "res://scenes/arena.tscn"
const HX := 14.0
const HZ := 18.0
const WALL_H := 6.6

var mats: Dictionary = {}
var tile: Dictionary = {}
var st: Dictionary = {}
var order: Array[String] = []
var cols: Array = []
var cyls: Array = []
var sign_rects: Dictionary = {}
var decal_rects: Dictionary = {}
var stats := {"tris": 0}


func _init() -> void:
	load_manifests()
	setup_materials()
	for m in order:
		var s := SurfaceTool.new()
		s.begin(Mesh.PRIMITIVE_TRIANGLES)
		st[m] = s
	build_all()
	finalize()


func load_manifests() -> void:
	var a = JSON.parse_string(FileAccess.get_file_as_string(TEX + "signs_atlas.json"))
	var b = JSON.parse_string(FileAccess.get_file_as_string(TEX + "decals_atlas.json"))
	if a == null or b == null:
		push_error("Atlas manifests missing — run tools/gen_assets.py first")
		quit(1)
		return
	sign_rects = a
	decal_rects = b


# ---------------------------------------------------------------------------
# Materials
# ---------------------------------------------------------------------------
func tex_mat(name: String, file: String, tile_v: Vector2, tint := Color.WHITE, rough := 0.9) -> void:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.albedo_texture = load(TEX + file)
	m.albedo_color = tint
	m.roughness = rough
	m.metallic = 0.0
	m.metallic_specular = 0.35
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mats[name] = m
	tile[name] = tile_v
	order.append(name)


func flat_mat(name: String, color: Color, rough := 0.78, emission := 0.0, double_sided := false) -> void:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.albedo_color = color
	m.roughness = rough
	m.metallic = 0.0
	m.metallic_specular = 0.3
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emission
	if double_sided:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mats[name] = m
	tile[name] = Vector2.ONE
	order.append(name)


func setup_materials() -> void:
	tex_mat("floor", "floor_slab.jpg", Vector2(4.0, 4.0), Color(0.70, 0.68, 0.63), 0.86)
	tex_mat("ground", "concrete_trim.jpg", Vector2(7.0, 7.0), Color(0.36, 0.40, 0.46), 0.92)
	tex_mat("wall", "wall_panel.jpg", Vector2(3.2, 3.2), Color(0.78, 0.76, 0.72), 0.9)
	tex_mat("trim", "concrete_trim.jpg", Vector2(2.4, 2.4), Color(0.74, 0.74, 0.73), 0.88)
	tex_mat("trim_dark", "concrete_trim.jpg", Vector2(2.4, 2.4), Color(0.58, 0.62, 0.70), 0.88)
	tex_mat("metal", "metal_deck.jpg", Vector2(1.7, 1.7), Color(0.96, 0.98, 1.0), 0.62)
	tex_mat("planks", "planks.jpg", Vector2(1.4, 1.4), Color(1.05, 0.95, 0.82), 0.9)
	tex_mat("cor_orange", "corrugated_orange.jpg", Vector2(2.5, 2.5), Color(1.04, 1.0, 0.96), 0.7)
	tex_mat("cor_teal", "corrugated_teal.jpg", Vector2(2.5, 2.5), Color(1.0, 1.02, 1.0), 0.7)
	tex_mat("cor_navy", "corrugated_navy.jpg", Vector2(2.5, 2.5), Color(1.0, 1.0, 1.0), 0.7)
	tex_mat("cor_cream", "corrugated_cream.jpg", Vector2(2.5, 2.5), Color(1.02, 1.0, 0.95), 0.72)
	tex_mat("hazard", "hazard_stripe.png", Vector2(1.4, 0.7), Color(1.0, 1.0, 1.0), 0.8)
	tex_mat("bld_cream", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.98, 0.90, 0.78), 0.92)
	tex_mat("bld_coral", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.93, 0.55, 0.42), 0.92)
	tex_mat("bld_teal", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.36, 0.68, 0.70), 0.92)
	tex_mat("bld_sand", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.88, 0.78, 0.60), 0.92)
	tex_mat("bld_white", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.95, 0.96, 0.97), 0.92)
	tex_mat("bld_blue", "building_facade.jpg", Vector2(8.0, 6.0), Color(0.48, 0.60, 0.78), 0.92)

	flat_mat("paint_orange", Color("#e2621c"), 0.7)
	flat_mat("paint_teal", Color("#0f9296"), 0.7)
	flat_mat("paint_cream", Color("#d8c5a0"), 0.82)
	flat_mat("paint_white", Color("#f4f0e6"), 0.82)
	flat_mat("paint_yellow", Color("#f6bb2e"), 0.72)
	flat_mat("paint_red", Color("#cf3b2c"), 0.7)
	flat_mat("paint_navy", Color("#17283b"), 0.72)
	flat_mat("paint_steel", Color("#7e8b97"), 0.55)
	flat_mat("rubber", Color("#1b1e22"), 0.95)
	flat_mat("leaf", Color("#3f9a52"), 0.85, 0.0, true)
	flat_mat("leaf_dark", Color("#2c7a48"), 0.85, 0.0, true)
	flat_mat("trunk", Color("#7a5a3e"), 0.92)
	flat_mat("flag_o", Color("#e56a24"), 0.85, 0.0, true)
	flat_mat("flag_t", Color("#159a9c"), 0.85, 0.0, true)
	flat_mat("flag_c", Color("#f1e6cf"), 0.85, 0.0, true)
	flat_mat("flag_y", Color("#f6bb2e"), 0.85, 0.0, true)
	flat_mat("em_orange", Color("#ff8a3a"), 0.4, 1.6)
	flat_mat("em_teal", Color("#38d6d1"), 0.4, 1.6)
	flat_mat("em_cream", Color("#ffe6ae"), 0.5, 1.2)
	flat_mat("em_red", Color("#ff4a35"), 0.4, 1.5)

	# banners (double-sided fabric), signs and floor decals
	flat_mat("flag_orange", Color("#e56a24"), 0.85, 0.0, true)
	flat_mat("flag_teal", Color("#159a9c"), 0.85, 0.0, true)

	var sm := StandardMaterial3D.new()
	sm.resource_name = "sign"
	sm.albedo_texture = load(TEX + "signs_atlas.png")
	sm.albedo_color = Color(1.08, 1.08, 1.08)
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	sm.alpha_scissor_threshold = 0.45
	sm.vertex_color_use_as_albedo = true
	sm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mats["sign"] = sm
	tile["sign"] = Vector2.ONE
	order.append("sign")

	var dm := StandardMaterial3D.new()
	dm.resource_name = "decal"
	dm.albedo_texture = load(TEX + "decals_atlas.png")
	dm.vertex_color_use_as_albedo = true
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	dm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mats["decal"] = dm
	tile["decal"] = Vector2.ONE
	order.append("decal")


# ---------------------------------------------------------------------------
# Low-level mesh helpers
# ---------------------------------------------------------------------------
func _v(s: SurfaceTool, p: Vector3, n: Vector3, col: Color, t: Vector2) -> void:
	s.set_normal(n)
	s.set_color(col)
	s.set_uv(uv_world(n, p, t))
	s.add_vertex(p)


func _vs(s: SurfaceTool, p: Vector3, n: Vector3, col: Color, uv: Vector2) -> void:
	s.set_normal(n)
	s.set_color(col)
	s.set_uv(uv)
	s.add_vertex(p)


func uv_world(n: Vector3, p: Vector3, t: Vector2) -> Vector2:
	if absf(n.y) > 0.7:
		return Vector2(p.x / t.x, (p.z if n.y > 0.0 else -p.z) / t.y)
	if absf(n.z) >= absf(n.x):
		return Vector2((p.x if n.z > 0.0 else -p.x) / t.x, -p.y / t.y)
	return Vector2((-p.z if n.x > 0.0 else p.z) / t.x, -p.y / t.y)


## Upright textured plane. p = top-left, u = right, v = down, n = outward.
func plane(m: String, p: Vector3, u: Vector3, v: Vector3, w: float, h: float, n: Vector3, col := Color.WHITE, t := Vector2.ZERO) -> void:
	var s: SurfaceTool = st[m]
	var tt: Vector2 = t if t != Vector2.ZERO else tile[m]
	var a := p
	var b := p + u * w
	var c := b + v * h
	var d := p + v * h
	_v(s, a, n, col, tt); _v(s, b, n, col, tt); _v(s, c, n, col, tt)
	_v(s, a, n, col, tt); _v(s, c, n, col, tt); _v(s, d, n, col, tt)
	stats.tris += 2


## Axis-aligned textured box. skip_bottom for boxes resting on the ground.
func box(m: String, x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, col := Color.WHITE, skip_bottom := true, t := Vector2.ZERO) -> void:
	var dx := x1 - x0
	var dy := y1 - y0
	var dz := z1 - z0
	plane(m, Vector3(x0, y1, z1), Vector3.RIGHT, Vector3.DOWN, dx, dy, Vector3.BACK, col, t)
	plane(m, Vector3(x1, y1, z0), Vector3.LEFT, Vector3.DOWN, dx, dy, Vector3.FORWARD, col, t)
	plane(m, Vector3(x1, y1, z1), Vector3.FORWARD, Vector3.DOWN, dz, dy, Vector3.RIGHT, col, t)
	plane(m, Vector3(x0, y1, z0), Vector3.BACK, Vector3.DOWN, dz, dy, Vector3.LEFT, col, t)
	plane(m, Vector3(x0, y1, z0), Vector3.RIGHT, Vector3.BACK, dx, dz, Vector3.UP, col, t)
	stats.tris += 8
	if not skip_bottom:
		plane(m, Vector3(x0, y0, z1), Vector3.RIGHT, Vector3.FORWARD, dx, dz, Vector3.DOWN, col, t)
		stats.tris += 2


## Box + its 180-degree rotated twin around the arena centre.
func pbox(m: String, x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, col := Color.WHITE, skip_bottom := true, t := Vector2.ZERO) -> void:
	box(m, x0, y0, z0, x1, y1, z1, col, skip_bottom, t)
	box(m, -x1, y0, -z1, -x0, y1, -z0, col, skip_bottom, t)


func tri_raw(m: String, a: Vector3, b: Vector3, c: Vector3, n: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, col := Color.WHITE) -> void:
	var s: SurfaceTool = st[m]
	_vs(s, a, n, col, ua); _vs(s, b, n, col, ub); _vs(s, c, n, col, uc)
	stats.tris += 1


func quad_raw(m: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2, col := Color.WHITE) -> void:
	var n := -( (b - a).cross(d - a) ).normalized()
	var s: SurfaceTool = st[m]
	_vs(s, a, n, col, ua); _vs(s, b, n, col, ub); _vs(s, c, n, col, uc)
	_vs(s, a, n, col, ua); _vs(s, c, n, col, uc); _vs(s, d, n, col, ud)
	stats.tris += 2


## Low-poly prism / tapered trunk. r0 = top radius, r1 = bottom radius.
func prism(m: String, cx: float, cz: float, y0: float, y1: float, r0: float, r1: float, sides: int, col := Color.WHITE, cap_top := true, cap_bot := false) -> void:
	var s: SurfaceTool = st[m]
	var tt: Vector2 = tile.get(m, Vector2.ONE)
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		var t0 := Vector3(cx, y1, cz) + d0 * r0
		var t1 := Vector3(cx, y1, cz) + d1 * r0
		var b0 := Vector3(cx, y0, cz) + d0 * r1
		var b1 := Vector3(cx, y0, cz) + d1 * r1
		var n := (d0 + d1).normalized()
		if r0 != r1:
			var slope := (r1 - r0) / maxf(y1 - y0, 0.001)
			n = (n + Vector3.UP * slope).normalized()
		# outward-facing CW: t0 (TL) -> t1 (TR) -> b1 (BR) -> b0 (BL)
		_v(s, t0, n, col, tt); _v(s, b1, n, col, tt); _v(s, t1, n, col, tt)
		_v(s, t0, n, col, tt); _v(s, b0, n, col, tt); _v(s, b1, n, col, tt)
		stats.tris += 2
	if cap_top:
		var c := Vector3(cx, y1, cz)
		for i in sides:
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(i + 1) / float(sides)
			# centre, p_i, p_i+1 is clockwise seen from above
			_v(s, c, Vector3.UP, col, tt)
			_v(s, Vector3(cx, y1, cz) + Vector3(cos(a0), 0, sin(a0)) * r0, Vector3.UP, col, tt)
			_v(s, Vector3(cx, y1, cz) + Vector3(cos(a1), 0, sin(a1)) * r0, Vector3.UP, col, tt)
			stats.tris += 1
	if cap_bot:
		var c2 := Vector3(cx, y0, cz)
		for i in sides:
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(i + 1) / float(sides)
			_v(s, c2, Vector3.DOWN, col, tt)
			_v(s, Vector3(cx, y0, cz) + Vector3(cos(a1), 0, sin(a1)) * r1, Vector3.DOWN, col, tt)
			_v(s, Vector3(cx, y0, cz) + Vector3(cos(a0), 0, sin(a0)) * r1, Vector3.DOWN, col, tt)
			stats.tris += 1


# ---------------------------------------------------------------------------
# Signs & decals
# ---------------------------------------------------------------------------
func sign_q(name: String, tl: Vector3, u: Vector3, v: Vector3, w: float, h: float, col := Color.WHITE) -> void:
	var uv: Array = sign_rects[name]["uv"]
	var s: SurfaceTool = st["sign"]
	var n := -(u.cross(v)).normalized()
	var a := tl
	var b := tl + u * w
	var c := b + v * h
	var d := tl + v * h
	_vs(s, a, n, col, Vector2(uv[0], uv[1])); _vs(s, b, n, col, Vector2(uv[2], uv[1])); _vs(s, c, n, col, Vector2(uv[2], uv[3]))
	_vs(s, a, n, col, Vector2(uv[0], uv[1])); _vs(s, c, n, col, Vector2(uv[2], uv[3])); _vs(s, d, n, col, Vector2(uv[0], uv[3]))
	stats.tris += 2


func rot180(v: Vector3) -> Vector3:
	return Vector3(-v.x, v.y, -v.z)


## Sign + 180-degree rotated twin (the twin's text stays readable).
func psign(name: String, tl: Vector3, u: Vector3, v: Vector3, w: float, h: float) -> void:
	sign_q(name, tl, u, v, w, h)
	sign_q(name, rot180(tl), rot180(u), rot180(v), w, h)


## Sign whose south-half texture differs from the north-half one.
func psign2(name_s: String, name_n: String, tl: Vector3, u: Vector3, v: Vector3, w: float, h: float) -> void:
	sign_q(name_s, tl, u, v, w, h)
	sign_q(name_n, rot180(tl), rot180(u), rot180(v), w, h)


## Sign centred on a point.
func sign_c(name: String, c: Vector3, u: Vector3, v: Vector3, w: float, h: float) -> void:
	sign_q(name, c - u * (w * 0.5) - v * (h * 0.5), u, v, w, h)


func psign_c(name: String, c: Vector3, u: Vector3, v: Vector3, w: float, h: float) -> void:
	sign_c(name, c, u, v, w, h)
	sign_c(name, rot180(c), rot180(u), rot180(v), w, h)


func decal(name: String, cx: float, y: float, cz: float, w: float, h: float, yaw: float, col: Color) -> void:
	var uv: Array = decal_rects[name]["uv"]
	var right := Vector3.RIGHT.rotated(Vector3.UP, yaw)
	var down := Vector3.BACK.rotated(Vector3.UP, yaw)
	var c := Vector3(cx, y, cz)
	var a := c - right * (w * 0.5) - down * (h * 0.5)
	var b := a + right * w
	var cc := b + down * h
	var d := a + down * h
	var s: SurfaceTool = st["decal"]
	_vs(s, a, Vector3.UP, col, Vector2(uv[0], uv[1])); _vs(s, b, Vector3.UP, col, Vector2(uv[2], uv[1])); _vs(s, cc, Vector3.UP, col, Vector2(uv[2], uv[3]))
	_vs(s, a, Vector3.UP, col, Vector2(uv[0], uv[1])); _vs(s, cc, Vector3.UP, col, Vector2(uv[2], uv[3])); _vs(s, d, Vector3.UP, col, Vector2(uv[0], uv[3]))
	stats.tris += 2


# ---------------------------------------------------------------------------
# Collision helpers
# ---------------------------------------------------------------------------
func cbox(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float) -> void:
	cols.append({"p": Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5),
		"s": Vector3(absf(x1 - x0), absf(y1 - y0), absf(z1 - z0)), "rx": 0.0})


func pcbox(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float) -> void:
	cbox(x0, y0, z0, x1, y1, z1)
	cbox(-x1, y0, -z1, -x0, y1, -z0)


func cbox_center(c: Vector3, s: Vector3, rx_deg := 0.0) -> void:
	cols.append({"p": c, "s": s, "rx": deg_to_rad(rx_deg)})


## Sloped ramp collider whose top surface runs through (z0,y0) -> (z1,y1).
func cramp(xc: float, z0: float, y0: float, z1: float, y1: float, width: float, thick := 0.24) -> void:
	var ang := atan2(y0 - y1, z1 - z0)
	var ln := sqrt((z1 - z0) * (z1 - z0) + (y1 - y0) * (y1 - y0))
	var nrm := Vector3(0.0, cos(ang), sin(ang))
	var top_mid := Vector3(xc, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
	cols.append({"p": top_mid - nrm * (thick * 0.5), "s": Vector3(width, thick, ln + 0.15), "rx": ang})


func ccyl(x: float, y0: float, z: float, r: float, h: float) -> void:
	cyls.append({"p": Vector3(x, (y0 + y0 + h) * 0.5, z), "r": r, "h": h})
# ---------------------------------------------------------------------------
# 10. Shell: floor, perimeter walls, trim, spawn zone
# ---------------------------------------------------------------------------
func build_all() -> void:
	build_shell()
	build_center()
	build_containers()
	build_overlooks()
	build_bodega()
	build_cover()
	build_props()
	build_skyline()


func build_shell() -> void:
	# playable floor + surrounding ground
	plane("floor", Vector3(-HX, 0.0, -HZ), Vector3.RIGHT, Vector3.BACK, HX * 2.0, HZ * 2.0, Vector3.UP)
	cbox(-HX - 1.0, -1.0, -HZ - 1.0, HX + 1.0, 0.0, HZ + 1.0)
	plane("ground", Vector3(-80.0, -0.08, -80.0), Vector3.RIGHT, Vector3.BACK, 160.0, 160.0, Vector3.UP)

	# perimeter walls (thick boxes; outer faces never seen closely)
	box("wall", HX, 0.0, -HZ - 0.7, HX + 0.7, WALL_H, HZ + 0.7, Color.WHITE, false)
	box("wall", -HX - 0.7, 0.0, -HZ - 0.7, -HX, WALL_H, HZ + 0.7, Color.WHITE, false)
	box("wall", -HX - 0.7, 0.0, -HZ - 0.7, HX + 0.7, WALL_H, -HZ, Color.WHITE, false)
	box("wall", -HX - 0.7, 0.0, HZ, HX + 0.7, WALL_H, HZ + 0.7, Color.WHITE, false)
	cbox(-HX - 1.4, 0.0, -HZ - 1.4, -HX, 8.0, HZ + 1.4)
	cbox(HX, 0.0, -HZ - 1.4, HX + 1.4, 8.0, HZ + 1.4)
	cbox(-HX - 1.4, 0.0, -HZ - 1.4, HX + 1.4, 8.0, -HZ)
	cbox(-HX - 1.4, 0.0, HZ, HX + 1.4, 8.0, HZ + 1.4)

	# wall caps + base plinth
	box("trim", HX - 0.16, WALL_H - 0.26, -HZ - 0.7, HX + 0.7, WALL_H, HZ + 0.7)
	box("trim", -HX - 0.7, WALL_H - 0.26, -HZ - 0.7, -HX + 0.16, WALL_H, HZ + 0.7)
	box("trim", -HX - 0.7, WALL_H - 0.26, -HZ - 0.7, HX + 0.7, WALL_H, -HZ + 0.16)
	box("trim", -HX - 0.7, WALL_H - 0.26, HZ - 0.16, HX + 0.7, WALL_H, HZ + 0.7)

	box("trim_dark", -HX, 0.0, -HZ, -HX + 0.09, 0.44, HZ)
	box("trim_dark", HX - 0.09, 0.0, -HZ, HX, 0.44, HZ)
	box("trim_dark", -HX, 0.0, -HZ, HX, 0.44, -HZ + 0.09)
	box("trim_dark", -HX, 0.0, HZ - 0.09, HX, 0.44, HZ)

	# team accent band (south half = orange, north half = teal)
	var band_y0 := 2.42
	var band_y1 := 2.84
	box("paint_orange", -HX, band_y0, 0.0, -HX + 0.065, band_y1, HZ)
	box("paint_teal", -HX, band_y0, -HZ, -HX + 0.065, band_y1, 0.0)
	box("paint_orange", HX - 0.065, band_y0, 0.0, HX, band_y1, HZ)
	box("paint_teal", HX - 0.065, band_y0, -HZ, HX, band_y1, 0.0)
	box("paint_orange", -HX, band_y0, HZ - 0.065, HX, band_y1, HZ)
	box("paint_teal", -HX, band_y0, -HZ, HX, band_y1, -HZ + 0.065)
	# thin cream pinstripes framing the band
	for cfg in [[band_y0 - 0.07, band_y0 - 0.03], [band_y1 + 0.03, band_y1 + 0.07]]:
		var a: float = cfg[0]
		var b: float = cfg[1]
		box("paint_cream", -HX, a, -HZ, -HX + 0.05, b, HZ)
		box("paint_cream", HX - 0.05, a, -HZ, HX, b, HZ)
		box("paint_cream", -HX, a, -HZ, HX, b, -HZ + 0.05)
		box("paint_cream", -HX, a, HZ - 0.05, HX, b, HZ)

	# end-wall pilasters (rotationally symmetric set)
	for px in [-10.4, -4.4, 4.4, 10.4]:
		for sz in [1.0, -1.0]:
			var zf: float = 18.0 * sz
			var z0: float = minf(zf, zf - 0.3 * sz)
			var z1: float = maxf(zf, zf - 0.3 * sz)
			box("trim", px - 0.32, 0.0, minf(zf, zf - 0.3 * sz), px + 0.32, 6.1, maxf(zf, zf - 0.3 * sz))
			box("trim_dark", px - 0.42, 0.0, minf(zf, zf - 0.38 * sz), px + 0.42, 0.72, maxf(zf, zf - 0.38 * sz))
			box("trim_dark", px - 0.40, 5.86, minf(zf, zf - 0.36 * sz), px + 0.40, 6.1, maxf(zf, zf - 0.36 * sz))
			box("paint_navy", px - 0.10, 0.72, minf(zf, zf - 0.34 * sz), px + 0.10, 5.86, maxf(zf, zf - 0.34 * sz))
			cbox(px - 0.34, 0.0, minf(zf, zf - 0.32 * sz), px + 0.34, 6.1, maxf(zf, zf - 0.32 * sz))

	# side-wall pilasters near the spawn ends
	for pz in [15.6, 12.9]:
		for sx in [1.0, -1.0]:
			var xf: float = 14.0 * sx
			var x0: float = minf(xf, xf - 0.3 * sx)
			var x1: float = maxf(xf, xf - 0.3 * sx)
			box("trim", x0, 0.0, pz - 0.32, x1, 6.1, pz + 0.32)
			box("trim", x0, 0.0, -pz - 0.32, x1, 6.1, -pz + 0.32)
			box("trim_dark", minf(xf, xf - 0.38 * sx), 0.0, pz - 0.42, maxf(xf, xf - 0.38 * sx), 0.72, pz + 0.42)
			box("trim_dark", minf(xf, xf - 0.36 * sx), 5.86, pz - 0.40, maxf(xf, xf - 0.36 * sx), 6.1, pz + 0.40)
			box("trim_dark", minf(xf, xf - 0.38 * sx), 0.0, -pz - 0.42, maxf(xf, xf - 0.38 * sx), 0.72, -pz + 0.42)
			box("trim_dark", minf(xf, xf - 0.36 * sx), 5.86, -pz - 0.40, maxf(xf, xf - 0.36 * sx), 6.1, -pz + 0.40)
			box("paint_navy", minf(xf, xf - 0.34 * sx), 0.72, pz - 0.10, maxf(xf, xf - 0.34 * sx), 5.86, pz + 0.10)
			box("paint_navy", minf(xf, xf - 0.34 * sx), 0.72, -pz - 0.10, maxf(xf, xf - 0.34 * sx), 5.86, -pz + 0.10)

	# corner columns
	for sx in [1.0, -1.0]:
		for sz in [1.0, -1.0]:
			var cx0: float = 13.25 * sx
			var cx1: float = 14.25 * sx
			var cz0: float = 17.25 * sz
			var cz1: float = 18.25 * sz
			box("trim_dark", minf(cx0, cx1), 0.0, minf(cz0, cz1), maxf(cx0, cx1), WALL_H - 0.2, maxf(cz0, cz1))
			box("hazard", minf(cx0 - 0.05 * sx, cx1), 0.0, minf(cz0 - 0.05 * sz, cz1), maxf(cx0 - 0.05 * sx, cx1), 0.95, maxf(cz0 - 0.05 * sz, cz1), Color.WHITE, true, Vector2(1.0, 0.5))
			box("trim", minf(cx0 - 0.07 * sx, cx1), 5.95, minf(cz0 - 0.07 * sz, cz1), maxf(cx0 - 0.07 * sx, cx1), WALL_H - 0.2, maxf(cz0 - 0.07 * sz, cz1))
			cbox(minf(cx0, cx1), 0.0, minf(cz0, cz1), maxf(cx0, cx1), 6.5, maxf(cz0, cz1))

	build_spawns()


func build_spawns() -> void:
	# ---- Alpha (south, +Z) spawn pad & markings ----
	decal("spawn_ring", 0.0, 0.022, 14.5, 3.6, 3.6, 0.0, Color("#ff9b55"))
	decal("spawn_ticks", 0.0, 0.021, 16.4, 2.4, 2.4, 0.0, Color("#f4e7d2"))
	decal("arrow", 0.0, 0.023, 12.55, 0.95, 2.1, 0.0, Color("#ffb070"))
	decal("chevrons", 0.0, 0.021, 6.55, 1.35, 1.35, 0.0, Color("#f6c25a"))
	# ---- Bravo (north, -Z) rotated twins ----
	decal("spawn_ring", 0.0, 0.022, -14.5, 3.6, 3.6, PI, Color("#5fe6e2"))
	decal("spawn_ticks", 0.0, 0.021, -16.4, 2.4, 2.4, PI, Color("#f4e7d2"))
	decal("arrow", 0.0, 0.023, -12.55, 0.95, 2.1, PI, Color("#7fe9e4"))
	decal("chevrons", 0.0, 0.021, -6.55, 1.35, 1.35, PI, Color("#5fe6e2"))

	# big 07 stencils between spawn and centre deck
	decal("stencil_07", 0.0, 0.021, 8.65, 1.7, 3.4, 0.0, Color("#f2a25c"))
	decal("stencil_07", 0.0, 0.021, -8.65, 1.7, 3.4, PI, Color("#64d8d3"))
	# flank lane stencil
	decal("duel_1v1", -7.6, 0.021, 9.4, 2.9, 1.45, 0.0, Color("#f0e2c8"))
	decal("duel_1v1", 7.6, 0.021, -9.4, 2.9, 1.45, PI, Color("#f0e2c8"))
	decal("duel_1v1", 5.35, 0.021, 6.15, 2.6, 1.3, 0.0, Color("#f0c470"))
	decal("duel_1v1", -5.35, 0.021, -6.15, 2.6, 1.3, PI, Color("#7fdcd8"))

	# end-wall team banners on dark backing plates
	pbox("paint_navy", -2.62, 3.52, 17.93, 2.62, 5.58, 18.02, Color.WHITE, true)
	# thin accent bars above/below backing plate (team colours)
	box("paint_orange", -2.7, 5.62, 17.92, 2.7, 5.70, 18.0)
	box("paint_orange", -2.7, 3.40, 17.92, 2.7, 3.48, 18.0)
	box("paint_teal", -2.7, 5.62, -18.0, 2.7, 5.70, -17.92)
	box("paint_teal", -2.7, 3.40, -18.0, 2.7, 3.48, -17.92)
	psign2("alpha_banner", "bravo_banner", Vector3(2.38, 5.425, 17.92), Vector3.LEFT, Vector3.DOWN, 4.76, 1.738)

	# side-wall stencils in both spawn pockets (east wall faces -X, west wall faces +X)
	sign_q("stencil_alpha", Vector3(13.93, 3.72, 12.35), Vector3.BACK, Vector3.DOWN, 4.5, 0.714)
	sign_q("stencil_bravo", rot180(Vector3(13.93, 3.72, 12.35)), rot180(Vector3.BACK), Vector3.DOWN, 4.5, 0.714)
	sign_q("stencil_alpha", Vector3(-13.93, 3.72, 17.15), Vector3.FORWARD, Vector3.DOWN, 4.5, 0.714)
	sign_q("stencil_bravo", rot180(Vector3(-13.93, 3.72, 17.15)), rot180(Vector3.FORWARD), Vector3.DOWN, 4.5, 0.714)

	# spawn barrier walls with a 3.8 m centre gap
	for seg in [[-6.4, -1.9], [1.9, 6.4]]:
		var x0: float = seg[0]
		var x1: float = seg[1]
		pbox("trim", x0, 0.0, 11.17, x1, 1.16, 11.63)
		pbox("trim_dark", x0 - 0.03, 0.0, 11.13, x1 + 0.03, 0.22, 11.67)
		pbox("paint_cream", x0 - 0.05, 1.16, 11.13, x1 + 0.05, 1.27, 11.67)
		pcbox(x0, 0.0, 11.17, x1, 1.27, 11.63)
		# painted panel stripes: south barrier orange, north barrier teal
		box("paint_orange", x0 + 0.25, 0.42, 11.145, x1 - 0.25, 1.02, 11.17)
		box("paint_orange", x0 + 0.25, 0.42, 11.63, x1 - 0.25, 1.02, 11.655)
		box("paint_teal", x0 + 0.25, 0.42, -11.655, x1 - 0.25, 1.02, -11.63)
		box("paint_teal", x0 + 0.25, 0.42, -11.17, x1 - 0.25, 1.02, -11.145)
		# end posts (orange south / teal north) with cream marker caps
		for px in [x0, x1]:
			box("paint_orange", px - 0.10, 0.0, 11.10, px + 0.10, 1.46, 11.30)
			box("paint_teal", px - 0.10, 0.0, -11.30, px + 0.10, 1.46, -11.10)
			box("em_cream", px - 0.08, 1.46, 11.13, px + 0.08, 1.53, 11.27)
			box("em_cream", px - 0.08, 1.46, -11.27, px + 0.08, 1.53, -11.13)
			cbox(px - 0.10, 0.0, 11.10, px + 0.10, 1.5, 11.30)
			cbox(px - 0.10, 0.0, -11.30, px + 0.10, 1.5, -11.10)

	# directional plates on the barrier, facing each spawn
	# left segment ("MID" arrow points right towards the gap)
	psign("arrow_mid", Vector3(-4.875, 1.10, 11.645), Vector3.RIGHT, Vector3.DOWN, 1.35, 0.6)
	# right segment ("FLANK" arrow points right towards the side lane)
	psign("arrow_flank", Vector3(4.425, 1.10, 11.645), Vector3.RIGHT, Vector3.DOWN, 1.35, 0.6)

	# mid-flank wall plate above the container roofline
	psign("tag_07", Vector3(13.93, 4.42, 0.9), Vector3.BACK, Vector3.DOWN, 2.2, 0.6875)
# ---------------------------------------------------------------------------
# 20. Centre deck, stairs, pylon, low cover
# ---------------------------------------------------------------------------
func pair_block(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, cap_s: String, cap_n: String, cap_h := 0.10, kick := 0.0) -> void:
	# south half block
	box("trim", x0, y0, z0, x1, y1 - cap_h, z1)
	if kick > 0.0:
		box("trim_dark", x0 - 0.02, y0, z0 - 0.02, x1 + 0.02, y0 + kick, z1 + 0.02)
	box(cap_s, x0 - 0.03, y1 - cap_h, z0 - 0.03, x1 + 0.03, y1, z1 + 0.03)
	cbox(x0, y0, z0, x1, y1, z1)
	# north half rotated twin
	box("trim", -x1, y0, -z1, -x0, y1 - cap_h, -z0)
	if kick > 0.0:
		box("trim_dark", -x1 - 0.02, y0, -z1 - 0.02, -x0 + 0.02, y0 + kick, -z0 + 0.02)
	box(cap_n, -x1 - 0.03, y1 - cap_h, -z1 - 0.03, -x0 + 0.03, y1, -z0 + 0.03)
	cbox(-x1, y0, -z1, -x0, y1, -z0)


func build_center() -> void:
	# deck body: concrete base + steel deck cap
	box("trim", -4.2, 0.0, -4.2, 4.2, 0.92, 4.2)
	box("metal", -4.17, 0.92, -4.17, 4.17, 1.0, 4.17)
	cbox(-4.2, 0.0, -4.2, 4.2, 1.0, 4.2)
	# base plinth + hazard skirting
	box("trim_dark", -4.32, 0.0, -4.32, 4.32, 0.24, 4.32)
	box("hazard", -4.30, 0.24, -4.30, -1.88, 0.54, 4.30, Color.WHITE, true, Vector2(1.0, 0.45))
	box("hazard", 1.88, 0.24, -4.30, 4.30, 0.54, 4.30, Color.WHITE, true, Vector2(1.0, 0.45))
	box("paint_orange", -4.18, 1.0, 3.88, -1.86, 1.016, 4.18)
	box("paint_orange", 1.86, 1.0, 3.88, 4.18, 1.016, 4.18)
	box("paint_teal", -4.18, 1.0, -4.18, -1.86, 1.016, -3.88)
	box("paint_teal", 1.86, 1.0, -4.18, 4.18, 1.016, -3.88)
	# thin yellow edge strips along the east / west deck rims
	box("paint_yellow", 3.98, 1.0, -3.86, 4.16, 1.012, 3.86)
	box("paint_yellow", -4.16, 1.0, -3.86, -3.98, 1.012, 3.86)

	# stairs (visual steps + sloped collider), south and north
	var rise := 0.2
	var tread := 0.336
	for k in range(1, 5):
		var top := 1.0 - rise * k
		var za := 4.2 + tread * (k - 1)
		var zb := 4.2 + tread * k
		# south
		box("trim", -1.8, 0.0, za, 1.8, top, zb)
		box("paint_yellow", -1.8, top - 0.012, zb - 0.075, 1.8, top + 0.006, zb + 0.008)
		# north twin
		box("trim", -1.8, 0.0, -zb, 1.8, top, -za)
		box("paint_yellow", -1.8, top - 0.012, -zb - 0.008, 1.8, top + 0.006, -zb + 0.075)
	# cheek walls flanking the steps (low concrete kerbs)
	for sx in [1.0, -1.0]:
		for sz in [1.0, -1.0]:
			var xa: float = 1.8 * sx
			var xb: float = 2.05 * sx
			var zt: float = 4.2 * sz
			var zb2: float = 5.88 * sz
			# sloped kerb collider is omitted; only a short decorative newel at the top
			box("trim_dark", minf(xa, xb), 0.0, minf(zt, zt + 0.32 * sz), maxf(xa, xb), 1.12 + (0.0 if sz > 0.0 else 0.0), maxf(zt, zt + 0.32 * sz))
			box("paint_yellow", minf(xa, xb) - 0.01, 1.12, minf(zt, zt + 0.32 * sz) - 0.01, maxf(xa, xb) + 0.01, 1.17, maxf(zt, zt + 0.32 * sz) + 0.01)
			cbox(minf(xa, xb), 0.0, minf(zt, zt + 0.32 * sz), maxf(xa, xb), 1.17, maxf(zt, zt + 0.32 * sz))
	cramp(0.0, 4.2, 1.0, 5.88, 0.0, 3.6, 0.24)
	cramp(0.0, -5.88, 0.0, -4.2, 1.0, 3.6, 0.24)

	# ---- central pylon ----
	# plinth
	box("trim_dark", -1.08, 1.0, -1.08, 1.08, 1.42, 1.08)
	box("hazard", -1.10, 1.42, -1.10, 1.10, 1.54, 1.10, Color.WHITE, true, Vector2(1.0, 0.5))
	# navy column
	box("paint_navy", -0.75, 1.5, -0.75, 0.75, 6.35, 0.75)
	# steel corner strips
	for sx in [1.0, -1.0]:
		for sz in [1.0, -1.0]:
			box("trim_dark", minf(0.71 * sx, 0.80 * sx), 1.5, minf(0.71 * sz, 0.80 * sz), maxf(0.71 * sx, 0.80 * sx), 6.35, maxf(0.71 * sz, 0.80 * sz))
	# horizontal accent stripes under and above the sign panels
	box("paint_yellow", -0.76, 2.96, -0.76, 0.76, 3.03, 0.76)
	box("paint_cream", -0.76, 5.36, -0.76, 0.76, 5.41, 0.76)
	# hazard collar + cap
	box("hazard", -0.79, 6.08, -0.79, 0.79, 6.35, 0.79, Color.WHITE, true, Vector2(1.0, 0.4))
	box("trim_dark", -0.92, 6.35, -0.92, 0.92, 6.58, 0.92)
	box("paint_yellow", -0.94, 6.50, -0.94, 0.94, 6.56, 0.94)
	cbox(-1.10, 1.0, -1.10, 1.10, 6.58, 1.10)

	# sign panels (1.40 x 2.053 m)
	var sw := 1.40
	var sh := 2.053
	sign_q("pylon_07", Vector3(-sw * 0.5, 5.18, 0.762), Vector3.RIGHT, Vector3.DOWN, sw, sh)
	sign_q("pylon_07", Vector3(sw * 0.5, 5.18, -0.762), Vector3.LEFT, Vector3.DOWN, sw, sh)
	sign_q("pylon_side", Vector3(0.762, 5.18, sw * 0.5), Vector3.FORWARD, Vector3.DOWN, sw, sh)
	sign_q("pylon_side", Vector3(-0.762, 5.18, -sw * 0.5), Vector3.BACK, Vector3.DOWN, sw, sh)

	# beacon mast (lantern spins separately, added in finalize)
	prism("paint_steel", 0.0, 0.0, 6.58, 8.05, 0.05, 0.09, 8)

	# ---- low cover walls on the deck (pair = orange cap south / teal cap north) ----
	pair_block(1.25, 1.0, 1.95, 3.85, 2.10, 2.30, "paint_orange", "paint_teal", 0.10, 0.10)
	pair_block(-3.85, 1.0, -0.55, -3.50, 2.10, 1.55, "paint_orange", "paint_teal", 0.10, 0.10)
	pair_block(-3.55, 1.0, 2.92, -2.15, 2.02, 3.30, "paint_orange", "paint_teal", 0.10, 0.10)
# ---------------------------------------------------------------------------
# 30. Shipping containers + crate climb route
# ---------------------------------------------------------------------------
func tbox(ms: String, mn: String, x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, col := Color.WHITE, skip_bottom := true, t := Vector2.ZERO) -> void:
	box(ms, x0, y0, z0, x1, y1, z1, col, skip_bottom, t)
	box(mn, -x1, y0, -z1, -x0, y1, -z0, col, skip_bottom, t)


## Container at south-authored coordinates + its 180-degree twin at the opposite end.
## Authoring convention: ms is used on the south copy, mn on the north (rotated) copy.
## Door end is +Z on the authored copy, -Z on the twin. xc must be the x-centre.
func cont_pair(x0: float, z0: float, x1: float, z1: float, h: float, ms: String, mn: String, frame_m: String, xc: float, with_bars: bool) -> void:
	pbox("trim_dark", x0 - 0.05, 0.0, z0 - 0.05, x1 + 0.05, 0.14, z1 + 0.05)
	tbox(ms, mn, x0, 0.14, z0, x1, h, z1)
	# bottom and top rails
	var rails := [[0.12, 0.26], [h - 0.10, h + 0.03]]
	for ry in rails:
		var ya: float = ry[0]
		var yb: float = ry[1]
		pbox(frame_m, x0 - 0.045, ya, z0 - 0.045, x1 + 0.045, yb, z0 + 0.07)
		pbox(frame_m, x0 - 0.045, ya, z1 - 0.07, x1 + 0.045, yb, z1 + 0.045)
		pbox(frame_m, x0 - 0.045, ya, z0 + 0.07, x0 + 0.07, yb, z1 - 0.07)
		pbox(frame_m, x1 - 0.07, ya, z0 + 0.07, x1 + 0.045, yb, z1 - 0.07)
	# corner posts
	for cxy in [[x0, z0], [x1, z0]]:
		var cxp: float = cxy[0]
		var czp: float = cxy[1]
		var px0: float = cxp - 0.045 if cxp == x0 else cxp - 0.11
		var px1: float = cxp + 0.11 if cxp == x0 else cxp + 0.045
		var pz0: float = czp - 0.045 if czp == z0 else czp - 0.11
		var pz1: float = czp + 0.11 if czp == z0 else czp + 0.045
		pbox(frame_m, px0, 0.12, pz0, px1, h + 0.03, pz1)
	# roof ribs
	for rx in [x0 + 0.55, xc - 0.035, x1 - 0.62]:
		pbox(frame_m, rx, h, z0 + 0.22, rx + 0.07, h + 0.022, z1 - 0.22)
	# door end (+Z authored, -Z twin)
	tbox(ms, mn, x0 + 0.15, 0.34, z1, xc - 0.025, h - 0.17, z1 + 0.024)
	tbox(ms, mn, xc + 0.025, 0.34, z1, x1 - 0.15, h - 0.17, z1 + 0.024)
	pbox(frame_m, xc - 0.03, 0.32, z1 + 0.024, xc + 0.03, h - 0.16, z1 + 0.042)
	if with_bars:
		for bx in [x0 + 0.55, x0 + 1.12, x1 - 1.12, x1 - 0.55]:
			pbox("paint_steel", bx - 0.025, 0.30, z1 + 0.024, bx + 0.025, h - 0.14, z1 + 0.064)
			pbox("paint_steel", bx - 0.085, 1.18, z1 + 0.064, bx + 0.085, 1.23, z1 + 0.088)
	pcbox(x0, 0.0, z0, x1, h, z1)


func crate(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, belts: Array, base_y := -1.0) -> void:
	var by := y0 if base_y < 0.0 else base_y
	# body (full height from base) + rotated twin
	pbox("planks", x0, by, z0, x1, y1, z1)
	# corner battens (protrude 0.018)
	for cx in [x0, x1]:
		for cz in [z0, z1]:
			var bx0: float = cx - 0.018 if cx == x0 else cx - 0.065 + 0.018
			var bx1: float = cx + 0.065 - 0.018 if cx == x0 else cx + 0.018
			var bz0: float = cz - 0.018 if cz == z0 else cz - 0.065 + 0.018
			var bz1: float = cz + 0.065 - 0.018 if cz == z0 else cz + 0.018
			pbox("paint_navy", bx0, by, bz0, bx1, y1, bz1)
	# top / bottom perimeter bands
	for yy in [[y0 - 0.07, y0 + 0.02], [y1 - 0.075, y1 + 0.012]]:
		var ya: float = yy[0]
		var yb: float = yy[1]
		pbox("paint_navy", x0 - 0.018, ya, z0 - 0.018, x1 + 0.018, yb, z0 + 0.075)
		pbox("paint_navy", x0 - 0.018, ya, z1 - 0.075, x1 + 0.018, yb, z1 + 0.018)
		pbox("paint_navy", x0 - 0.018, ya, z0 + 0.075, x0 + 0.075, yb, z1 - 0.075)
		pbox("paint_navy", x1 - 0.075, ya, z0 + 0.075, x1 + 0.018, yb, z1 - 0.075)
	for belt in belts:
		var bb: float = belt
		pbox("trim_dark", x0 - 0.02, bb, z0 - 0.02, x1 + 0.02, bb + 0.085, z0 + 0.06)
		pbox("trim_dark", x0 - 0.02, bb, z1 - 0.06, x1 + 0.02, bb + 0.085, z1 + 0.02)
		pbox("trim_dark", x0 - 0.02, bb, z0 + 0.06, x0 + 0.06, bb + 0.085, z1 - 0.06)
		pbox("trim_dark", x1 - 0.06, bb, z0 + 0.06, x1 + 0.02, bb + 0.085, z1 - 0.06)
	pcbox(x0, by, z0, x1, y1, z1)


func build_containers() -> void:
	# Main team containers: teal north-west (authored) and orange south-east (twin).
	cont_pair(-9.8, -4.5, -6.6, 1.5, 2.5, "cor_teal", "cor_orange", "paint_navy", -8.2, true)

	# stencilled logistics logos on the arena-facing long sides
	sign_q("tideline_logo", Vector3(-6.575, 2.20, 0.2), Vector3.FORWARD, Vector3.DOWN, 3.4, 0.425, Color(0.98, 0.97, 0.92))
	sign_q("kestrel_logo", Vector3(6.575, 2.20, -0.2), Vector3.BACK, Vector3.DOWN, 3.4, 0.425, Color(0.99, 0.96, 0.9))
	# neon plates on the outer long sides (seen from the overlooks)
	psign("neon_duel", Vector3(-9.825, 2.30, -2.25), Vector3.BACK, Vector3.DOWN, 1.5, 0.5)
	# caution plates over the door ends
	psign("caution_plate", Vector3(-8.6, 2.2525, 1.595), Vector3.RIGHT, Vector3.DOWN, 0.8, 0.5455)

	# crate stairs: low crate (0.65 m) -> mid crate (1.50 m) -> container roof (2.50 m)
	crate(-8.95, 0.0, 2.85, -7.55, 0.65, 4.05, [], 0.0)
	crate(-9.0, 0.0, 1.5, -7.5, 1.50, 2.85, [0.72], 0.0)

	# cream 20-ft containers tucked under the overlook decks
	cont_pair(-13.78, 2.55, -11.48, 6.25, 2.2, "cor_cream", "cor_cream", "paint_navy", -12.63, false)
# ---------------------------------------------------------------------------
# 40. Overlooks (west/south + east/north) and Bodega kiosks
# ---------------------------------------------------------------------------
func build_overlooks() -> void:
	var px0 := -14.0
	var px1 := -10.8
	# slab: concrete body + steel deck cap, top at y = 2.60
	pbox("trim", px0, 2.30, 0.5, px1, 2.58, 8.5)
	pbox("metal", px0, 2.58, 0.5, px1, 2.60, 8.5)
	pcbox(px0, 2.30, 0.5, px1, 2.60, 8.5)
	# support posts along the inner edge
	for pz in [1.15, 4.4, 7.9]:
		pbox("paint_steel", -11.10, 0.0, pz - 0.13, -10.84, 2.30, pz + 0.13)
		pbox("paint_navy", -11.14, 0.0, pz - 0.17, -10.80, 0.24, pz + 0.17)
		pcbox(-11.10, 0.0, pz - 0.13, -10.84, 2.30, pz + 0.13)

	# parapets: inner edge with a 0.79 m jump gap at the north end + north end wall
	pbox("trim", -11.04, 2.60, 1.72, -10.82, 3.65, 8.5)
	pbox("trim_dark", -11.07, 3.65, 1.72, -10.79, 3.72, 8.5)
	pcbox(-11.04, 2.60, 1.72, -10.82, 3.72, 8.5)
	pbox("trim", -14.0, 2.60, 0.5, -10.82, 3.65, 0.76)
	pbox("trim_dark", -14.0, 3.65, 0.5, -10.79, 3.72, 0.79)
	pcbox(-14.0, 2.60, 0.5, -10.82, 3.72, 0.76)
	# gap edge markers
	pbox("paint_yellow", -11.05, 3.65, 1.64, -10.81, 3.80, 1.72)
	pbox("paint_yellow", -11.05, 3.65, 0.76, -10.81, 3.80, 0.84)
	# hazard strip on the parapet foot (arena side)
	pbox("hazard", -10.825, 2.60, 1.72, -10.80, 2.82, 8.5, Color.WHITE, true, Vector2(1.0, 0.35))

	# overlook sign on the arena-facing parapet face
	psign("overlook_sign", Vector3(-10.79, 3.404, 6.15), Vector3.FORWARD, Vector3.DOWN, 2.5, 0.508)

	# stairs: 13 risers x 0.2 m over 4.0 m (visual steps + sloped collider)
	var n := 13
	var tread := 4.0 / n
	for k in range(1, n):
		var top := 2.6 - 0.2 * k
		var za := 8.5 + tread * (k - 1)
		var zb := 8.5 + tread * k
		pbox("trim", -14.0, 0.0, za, -10.8, top, zb)
		pbox("paint_yellow", -14.0, top - 0.012, zb - 0.07, -10.8, top + 0.006, zb + 0.006)
	cramp(-12.4, 8.5, 2.6, 12.5, 0.0, 3.2, 0.24)
	cramp(12.4, -12.5, 0.0, -8.5, 2.6, 3.2, 0.24)
	# under-stair volume blockers
	pcbox(-14.0, 0.0, 8.5, -10.8, 1.55, 10.0)
	pcbox(-14.0, 0.0, 10.0, -10.8, 0.70, 11.3)
	# outer stringer skirt along the stair side (arena-facing)
	pbox("trim_dark", -10.87, 0.0, 8.5, -10.79, 1.0, 12.5)


func build_bodega() -> void:
	# kiosk body in the SE corner + rotated twin in the NW corner
	pbox("trim_dark", 10.66, 0.0, 9.36, 14.0, 0.46, 12.04)
	pbox("paint_cream", 10.7, 0.46, 9.4, 14.0, 2.86, 12.0)
	pbox("paint_navy", 10.62, 2.86, 9.32, 14.0, 3.02, 12.08)
	pbox("paint_cream", 10.7, 0.0, 9.4, 14.0, 0.46, 12.0)
	pcbox(10.7, 0.0, 9.4, 14.0, 3.02, 12.0)

	# roof clutter
	pbox("paint_steel", 12.1, 3.02, 9.95, 13.3, 3.46, 10.9)
	pbox("paint_navy", 12.05, 3.46, 9.9, 13.35, 3.54, 10.95)
	pbox("paint_navy", 12.2, 3.16, 9.93, 12.42, 3.38, 9.98)
	pbox("paint_navy", 12.55, 3.16, 9.93, 12.77, 3.38, 9.98)
	pbox("paint_navy", 12.9, 3.16, 9.93, 13.12, 3.38, 9.98)

	# ---- front face (x = 10.7, faces -X) ----
	# serving hatch: white frame, navy glass, mullions, warm light strip, wood counter
	pbox("paint_white", 10.66, 1.02, 9.89, 10.72, 2.14, 11.61)
	pbox("paint_navy", 10.63, 1.10, 9.97, 10.67, 2.06, 11.53)
	pbox("em_cream", 10.615, 1.84, 10.06, 10.64, 1.97, 10.72)
	pbox("paint_teal", 10.62, 1.70, 10.06, 10.64, 1.77, 11.44)
	pbox("paint_white", 10.60, 1.10, 10.47, 10.655, 2.06, 10.53)
	pbox("paint_white", 10.60, 1.10, 10.97, 10.655, 2.06, 11.03)
	pbox("paint_white", 10.60, 1.55, 9.97, 10.655, 1.61, 11.53)
	pbox("planks", 10.30, 1.0, 9.92, 10.72, 1.08, 11.58)
	pbox("paint_navy", 10.36, 0.88, 10.06, 10.68, 1.0, 10.16)
	pbox("paint_navy", 10.36, 0.88, 11.34, 10.68, 1.0, 11.44)
	# collision for the counter shelf
	cbox(10.30, 0.85, 9.92, 10.70, 1.08, 11.58)
	cbox(-10.70, 0.85, -11.58, -10.30, 1.08, -9.92)

	# striped awning (8 panels, alternating orange / cream)
	var az0 := 9.55
	var az1 := 11.85
	var dz := (az1 - az0) / 8.0
	for i in 8:
		var za := az0 + dz * i
		var zb := za + dz
		var am := "flag_o" if i % 2 == 0 else "flag_c"
		box(am, 9.85, 2.26, za, 10.72, 2.34, zb)
		box(am, -10.72, 2.26, -zb, -9.85, 2.34, -za)
		box(am, 9.83, 2.12, za, 9.87, 2.34, zb)   # front valance
		box(am, -9.87, 2.12, -zb, -9.83, 2.34, -za)
	# awning support arms
	pbox("paint_navy", 9.88, 2.34, 9.58, 9.94, 2.42, 9.70)
	pbox("paint_navy", 9.88, 2.34, 11.70, 9.94, 2.42, 11.82)

	# bodega sign above the awning
	sign_q("bodega_sign", Vector3(10.66, 2.86, 9.47), Vector3.BACK, Vector3.DOWN, 2.46, 0.5)
	sign_q("bodega_sign", Vector3(-10.66, 2.86, -9.47), Vector3.FORWARD, Vector3.DOWN, 2.46, 0.5)

	# ---- south face (z = 12.0, faces +Z; twin faces -Z) ----
	pbox("paint_navy", 11.0, 0.0, 12.0, 12.10, 2.24, 12.03)
	pbox("paint_teal", 11.06, 0.03, 12.03, 12.04, 2.18, 12.05)
	pbox("em_cream", 11.36, 1.42, 12.05, 11.74, 1.78, 12.062)
	pbox("paint_steel", 12.0, 1.0, 12.05, 12.09, 1.16, 12.11)
	# signs on the south face
	sign_q("open_24h", Vector3(11.025, 2.72, 12.045), Vector3.RIGHT, Vector3.DOWN, 1.05, 0.42)
	sign_q("open_24h", Vector3(-11.025, 2.72, -12.045), Vector3.LEFT, Vector3.DOWN, 1.05, 0.42)
	sign_q("soda_poster", Vector3(12.45, 1.99, 12.025), Vector3.RIGHT, Vector3.DOWN, 1.1, 0.733)
	sign_q("soda_poster", Vector3(-12.45, 1.99, -12.025), Vector3.LEFT, Vector3.DOWN, 1.1, 0.733)
# ---------------------------------------------------------------------------
# 50. Mid-field cover, props, skyline and palms
# ---------------------------------------------------------------------------
func pbarrel(x: float, z: float, mat_s: String, mat_n: String, y := 0.0) -> void:
	# authored copy (south) uses mat_s, rotated twin uses mat_n
	prism(mat_s, x, z, y, y + 0.94, 0.30, 0.30, 10, Color.WHITE, true, false)
	prism("paint_navy", x, z, y + 0.28, y + 0.34, 0.318, 0.318, 10, Color.WHITE, false, false)
	prism("paint_navy", x, z, y + 0.62, y + 0.68, 0.318, 0.318, 10, Color.WHITE, false, false)
	prism("paint_navy", x, z, y + 0.86, y + 0.96, 0.315, 0.32, 10, Color.WHITE, true, false)
	prism(mat_n, -x, -z, y, y + 0.94, 0.30, 0.30, 10, Color.WHITE, true, false)
	prism("paint_navy", -x, -z, y + 0.28, y + 0.34, 0.318, 0.318, 10, Color.WHITE, false, false)
	prism("paint_navy", -x, -z, y + 0.62, y + 0.68, 0.318, 0.318, 10, Color.WHITE, false, false)
	prism("paint_navy", -x, -z, y + 0.86, y + 0.96, 0.315, 0.32, 10, Color.WHITE, true, false)
	ccyl(x, y, z, 0.32, 0.96)
	ccyl(-x, y, -z, 0.32, 0.96)


func build_cover() -> void:
	# mid-field low concrete barriers (south authored, north rotated)
	pair_block(-7.6, 0.0, 6.05, -4.6, 1.18, 6.50, "paint_orange", "paint_teal", 0.10, 0.14)
	pair_block(10.15, 0.0, 5.55, 10.60, 1.15, 8.05, "paint_orange", "paint_teal", 0.10, 0.14)
	pair_block(2.65, 0.0, 8.55, 5.25, 1.15, 9.00, "paint_orange", "paint_teal", 0.10, 0.14)
	# hazard flashes on barrier ends facing the deck
	box("hazard", -7.62, 0.14, 6.05, -7.50, 0.62, 6.50, Color.WHITE, true, Vector2(0.8, 0.4))
	box("hazard", 7.50, 0.14, -6.50, 7.62, 0.62, -6.05, Color.WHITE, true, Vector2(0.8, 0.4))


func palm_trunk_and_crown(x: float, z: float, h: float, yaw: float) -> void:
	prism("trunk", x, z, 0.0, h, 0.15, 0.26, 6, Color.WHITE, false, false)
	# crown bulb
	prism("leaf_dark", x, z, h - 0.25, h + 0.25, 0.24, 0.16, 6, Color.WHITE, true, false)
	for i in 9:
		var a := yaw + TAU * float(i) / 9.0
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-sin(a), 0.0, cos(a))
		var base := Vector3(x, h + 0.10, z) + dir * 0.12
		var p1 := Vector3(x, h + 0.55, z) + dir * 1.15
		var p2 := Vector3(x, h - 0.35 - 0.18 * float(i % 2), z) + dir * (2.15 + 0.35 * float(i % 3))
		var w0 := 0.09
		var w1 := 0.40
		var w2 := 0.05
		var m := "leaf" if i % 2 == 0 else "leaf_dark"
		# two-segment frond (double-sided material, winding not critical)
		quad_raw(m, base + side * w0, base - side * w0, p1 - side * w1, p1 + side * w1,
			Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.5), Vector2(0, 0.5))
		quad_raw(m, p1 + side * w1, p1 - side * w1, p2 - side * w2, p2 + side * w2,
			Vector2(0, 0.5), Vector2(1, 0.5), Vector2(1, 1), Vector2(0, 1))


func palm_pair(x: float, z: float, h: float, yaw: float) -> void:
	palm_trunk_and_crown(x, z, h, yaw)
	palm_trunk_and_crown(-x, -z, h - 0.4, yaw + 0.6)


func building(mat: String, x0: float, z0: float, x1: float, z1: float, h: float, roof := "trim_dark") -> void:
	pbox(mat, x0, -0.1, z0, x1, h, z1)
	pbox(roof, x0 - 0.18, h, z0 - 0.18, x1 + 0.18, h + 0.38, z1 + 0.18)
	# parapet lip + rooftop block
	pbox(roof, x0 + 0.15, h + 0.38, z0 + 0.15, x1 - 0.15, h + 0.62, z0 + 0.45)
	pbox(roof, x0 + 0.15, h + 0.38, z1 - 0.45, x1 - 0.15, h + 0.62, z1 - 0.15)
	pbox(roof, x0 + 0.15, h + 0.38, z0 + 0.45, x0 + 0.45, h + 0.62, z1 - 0.45)
	pbox(roof, x1 - 0.45, h + 0.38, z0 + 0.45, x1 - 0.15, h + 0.62, z1 - 0.45)
	pbox("paint_steel", (x0 + x1) * 0.5 - 0.9, h + 0.38, (z0 + z1) * 0.5 - 0.7, (x0 + x1) * 0.5 + 0.9, h + 1.25, (z0 + z1) * 0.5 + 0.7)
	pbox("paint_navy", (x0 + x1) * 0.5 - 1.0, h + 1.25, (z0 + z1) * 0.5 - 0.8, (x0 + x1) * 0.5 + 1.0, h + 1.34, (z0 + z1) * 0.5 + 0.8)


func build_props() -> void:
	# barrel clusters: (south-authored x, z, south material, north material)
	pbarrel(-6.95, 11.95, "paint_orange", "paint_teal")
	pbarrel(-7.65, 11.30, "paint_orange", "paint_teal")
	pbarrel(5.45, 3.15, "paint_orange", "paint_teal")
	pbarrel(10.20, 8.75, "paint_navy", "paint_navy")
	pbarrel(-10.25, 9.05, "paint_teal", "paint_orange")
	pbarrel(12.95, 5.05, "paint_orange", "paint_teal")

	# plastic crate by each kiosk's outer wall + small planks stack near the mural
	crate(12.45, 0.0, 12.28, 13.35, 0.72, 13.08, [], 0.0)
	crate(12.55, 0.72, 12.45, 13.25, 1.32, 12.95, [], 0.72)
	crate(-9.25, 0.0, -15.55, -7.95, 0.55, -14.65, [], 0.0)

	# low planter boxes with fake shrubs along the end wall corners (visual + collider)
	pbox("trim_dark", -13.35, 0.0, 14.35, -10.25, 0.55, 15.05)
	pbox("leaf_dark", -13.15, 0.55, 14.5, -10.45, 0.78, 14.92)
	pcbox(-13.35, 0.0, 14.35, -10.25, 0.72, 15.05)


func build_skyline() -> void:
	# south & north rows
	building("bld_cream", -21.5, 23.5, -10.5, 30.0, 13.5)
	building("bld_coral", 9.0, 23.0, 19.5, 29.5, 16.2)
	building("bld_teal", -4.2, 24.8, 7.4, 31.5, 11.4)
	building("bld_sand", 21.5, 21.5, 31.0, 29.5, 14.0)
	building("bld_blue", -32.5, 20.5, -24.0, 28.5, 15.5)
	# east / west rows
	building("bld_white", 20.2, -15.8, 28.5, -3.5, 12.8)
	building("bld_blue", 20.8, 5.5, 29.5, 16.5, 15.0)
	# far towers for depth
	building("bld_sand", -13.5, 34.5, -3.0, 42.0, 19.5)
	building("bld_blue", 5.0, 35.5, 16.0, 43.0, 21.0)
	building("bld_coral", 34.0, -6.0, 43.0, 8.0, 19.0)
	building("bld_white", -43.0, -10.0, -34.5, 6.0, 18.0)

	# palms poking above the perimeter walls
	palm_pair(17.3, 14.6, 8.8, 0.4)
	palm_pair(17.8, -6.2, 7.8, 1.3)
	palm_pair(8.6, 20.9, 8.4, 2.1)
	palm_pair(-6.2, 20.7, 7.5, 0.9)
# ---------------------------------------------------------------------------
# 90. Finalize: bake mesh, colliders, lighting, scene
# ---------------------------------------------------------------------------
func finalize() -> void:
	# beacon pedestal (part of the merged mesh)
	box("paint_navy", -0.15, 8.0, -0.15, 0.15, 8.27, 0.15)
	box("paint_yellow", -0.17, 8.21, -0.17, 0.17, 8.26, 0.17)

	var mesh := ArrayMesh.new()
	mesh.resource_name = "arena_mesh"
	var total_tris := 0
	for m in order:
		var s: SurfaceTool = st[m]
		var arr: Array = s.commit_to_arrays()
		if arr == null or arr.is_empty() or arr[0] == null or arr[0].is_empty():
			continue
		var idx := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(idx, mats[m])
		mesh.surface_set_name(idx, m)
		total_tris += int(arr[0].size() / 3.0)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/meshes"))
	var err := ResourceSaver.save(mesh, MESH_OUT)
	if err != OK:
		push_error("Could not save mesh: %d" % err)
		quit(1)
		return
	mesh.take_over_path(MESH_OUT)

	var arena := Node3D.new()
	arena.name = "Arena"
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	arena.add_child(mi); mi.owner = arena

	# ---- collision ----
	var body := StaticBody3D.new()
	body.name = "Collision"
	arena.add_child(body); body.owner = arena
	for c in cols:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = c.s
		cs.shape = bs
		cs.position = c.p
		cs.rotation = Vector3(c.rx, 0.0, 0.0)
		body.add_child(cs); cs.owner = arena
	for c in cyls:
		var cs2 := CollisionShape3D.new()
		var cy := CylinderShape3D.new()
		cy.radius = c.r
		cy.height = c.h
		cs2.shape = cy
		cs2.position = c.p
		body.add_child(cs2); cs2.owner = arena

	# ---- sky + environment ----
	var sky_mat := PanoramaSkyMaterial.new()
	sky_mat.panorama = load(TEX + "sky.jpg")
	sky_mat.energy_multiplier = 1.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.sky_rotation = Vector3(0.0, deg_to_rad(20.0), 0.0)
	env.background_energy_multiplier = 1.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.73, 0.92)
	env.ambient_light_energy = 0.95
	env.ambient_light_sky_contribution = 0.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	env.tonemap_white = 1.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.72, 0.83, 0.95)
	env.fog_light_energy = 1.0
	env.fog_density = 0.0022
	env.fog_sky_affect = 0.0
	env.fog_sun_scatter = 0.1
	env.fog_aerial_perspective = 0.0
	env.ssr_enabled = false
	env.ssao_enabled = false
	env.ssil_enabled = false
	env.sdfgi_enabled = false
	env.glow_enabled = false
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	arena.add_child(we); we.owner = arena

	# ---- lights ----
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.84)
	sun.light_energy = 1.45
	sun.light_specular = 0.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 58.0
	sun.directional_shadow_split_1 = 0.28
	sun.directional_shadow_blend_splits = false
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 1.4
	sun.shadow_blur = 1.2
	arena.add_child(sun); sun.owner = arena

	var fill := DirectionalLight3D.new()
	fill.name = "SkyFill"
	fill.rotation_degrees = Vector3(-32.0, 140.0, 0.0)
	fill.light_color = Color(0.62, 0.78, 1.0)
	fill.light_energy = 0.32
	fill.light_specular = 0.15
	fill.shadow_enabled = false
	arena.add_child(fill); fill.owner = arena

	# ---- beacon (rotating lantern on top of the pylon) ----
	var beacon := Node3D.new()
	beacon.name = "Beacon"
	beacon.position = Vector3(0.0, 8.40, 0.0)
	beacon.set_script(load("res://scripts/beacon.gd"))
	arena.add_child(beacon); beacon.owner = arena
	var navy := StandardMaterial3D.new()
	navy.albedo_color = Color("#17283b"); navy.roughness = 0.6
	var eo := StandardMaterial3D.new()
	eo.albedo_color = Color("#ff8a3a"); eo.emission_enabled = true; eo.emission = Color("#ff8a3a"); eo.emission_energy_multiplier = 2.4
	var et := StandardMaterial3D.new()
	et.albedo_color = Color("#38d6d1"); et.emission_enabled = true; et.emission = Color("#38d6d1"); et.emission_energy_multiplier = 2.4
	var arm := MeshInstance3D.new(); arm.name = "Arm"
	var ab := BoxMesh.new(); ab.size = Vector3(0.86, 0.09, 0.11); ab.material = navy
	arm.mesh = ab; beacon.add_child(arm); arm.owner = arena
	var la := MeshInstance3D.new(); la.name = "LampOrange"
	var lb := BoxMesh.new(); lb.size = Vector3(0.15, 0.18, 0.15); lb.material = eo
	la.mesh = lb; la.position = Vector3(0.42, 0.02, 0.0); beacon.add_child(la); la.owner = arena
	var lc := MeshInstance3D.new(); lc.name = "LampTeal"
	var ld := BoxMesh.new(); ld.size = Vector3(0.15, 0.18, 0.15); ld.material = et
	lc.mesh = ld; lc.position = Vector3(-0.42, 0.02, 0.0); beacon.add_child(lc); lc.owner = arena

	# ---- markers ----
	var sa := Marker3D.new(); sa.name = "SpawnAlpha"; sa.position = Vector3(0.0, 0.05, 14.5)
	arena.add_child(sa); sa.owner = arena
	var sb := Marker3D.new(); sb.name = "SpawnBravo"; sb.position = Vector3(0.0, 0.05, -14.5); sb.rotation = Vector3(0.0, PI, 0.0)
	arena.add_child(sb); sb.owner = arena

	# ---- save ----
	var packed := PackedScene.new()
	var perr := packed.pack(arena)
	if perr != OK:
		push_error("Pack failed: %d" % perr)
		quit(1)
		return
	err = ResourceSaver.save(packed, SCENE_OUT)
	if err != OK:
		push_error("Scene save failed: %d" % err)
		quit(1)
		return
	print("DOCKSIDE 07 baked: %d surfaces, %d triangles, %d box colliders, %d cylinder colliders" % [mesh.get_surface_count(), total_tris, cols.size(), cyls.size()])
	var cf := FileAccess.open("res://docs/build_stats.json", FileAccess.WRITE)
	if cf:
		cf.store_string(JSON.stringify({"surfaces": mesh.get_surface_count(), "triangles": total_tris, "box_colliders": cols.size(), "cylinder_colliders": cyls.size()}, "  "))
		cf.close()
	quit(0)
