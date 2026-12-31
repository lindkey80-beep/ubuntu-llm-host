extends RefCounted
## Shared weapon table + model loader for DOCKSIDE 07.
##
## Third-person weapons are Riposte: Frontline models (M9, L96A1; MIT,
## Copyright (c) 2026 BenDBSS), baked from Riposte's procedural JS into
## res://assets/models/riposte_w_<slot>.res with the barrel along -Z and the
## origin at the right-hand grip (tools/build_riposte_viewmodel.gd). The AK-47
## is the CC0 loafbrr_1 "AK" converted into the same gun space with a separate
## detachable magazine (tools/build_ak47_loaf.gd).

const WEAPONS := [
	{
		"id": "pistol", "name": "M9", "short": "M9",
		"model": "res://assets/models/riposte_w_pistol.res",
		"raw_len": 0.237764, "raw_grip": Vector2(0.0, -0.12),
		"raw_sight": 0.71, "raw_muzzle": Vector2(2.10, 0.47),
		"length": 0.237764,
		"mag": 15, "reserve": 60, "auto": false,
		"interval": 0.19, "reload": 1.3, "reload_empty": 1.583,
		"damage": 14, "head": 32,
		"ads_fov": 64.0, "scope": false,
		"hip_pos": Vector3(0.215, -0.190, -0.50),
		"hip_rot": Vector3(0.02, 0.05, -0.02),
		"ads_pos": Vector3(0.0, -0.112, -0.48),
		"ads_rot": Vector3(0.0, 0.0, 0.0),
		"kick": 0.75, "cam_kick": 0.018,
	},
	{
		"id": "ak47", "name": "AK-47", "short": "AK",
		"model": "res://assets/models/riposte_w_ak47.res",
		"raw_len": 0.87899998, "raw_grip": Vector2(1.0, -0.28),
		"raw_sight": 0.85, "raw_muzzle": Vector2(3.82, 0.69),
		"length": 0.87899998,
		"mag": 30, "reserve": 90, "auto": true,
		"interval": 0.105, "reload": 2.25, "reload_empty": 2.7,
		"damage": 14, "head": 32,
		"ads_fov": 52.0, "scope": false,
		"hip_pos": Vector3(0.300, -0.255, -0.58),
		"hip_rot": Vector3(0.02, 0.06, -0.035),
		"ads_pos": Vector3(0.0, -0.179, -0.72),
		"ads_rot": Vector3(0.0, 0.0, 0.0),
		"kick": 1.0, "cam_kick": 0.026,
	},
	{
		"id": "sniper", "name": "L96A1", "short": "L96",
		"model": "res://assets/models/riposte_w_sniper.res",
		"raw_len": 1.22539997, "raw_grip": Vector2(-0.15, 0.05),
		"raw_sight": 0.79, "raw_muzzle": Vector2(3.98, 0.56),
		"length": 1.22539997,
		"mag": 5, "reserve": 25, "auto": false,
		"interval": 1.15, "reload": 2.7, "reload_empty": 3.067,
		"damage": 70, "head": 150,
		"ads_fov": 18.0, "scope": true,
		"hip_pos": Vector3(0.270, -0.235, -0.60),
		"hip_rot": Vector3(0.02, 0.05, -0.04),
		"ads_pos": Vector3(0.0, -0.131, -0.44),
		"ads_rot": Vector3(0.0, 0.0, 0.0),
		"kick": 1.6, "cam_kick": 0.055,
	},
]

# Blocky character palette (#rgb) reused for the first-person arms.
const SKIN := Color("#f7c896")
const TEAM_COLORS := {
	"ALPHA": {"main": Color("#e8702c"), "dark": Color("#7a3410")},
	"BRAVO": {"main": Color("#1aa6a8"), "dark": Color("#0d5058")},
}


static func def(id: String) -> Dictionary:
	for w in WEAPONS:
		if w.id == id:
			return w
	return WEAPONS[0]


static func def_index(index: int) -> Dictionary:
	return WEAPONS[clampi(index, 0, WEAPONS.size() - 1)]


static func scale_of(w: Dictionary) -> float:
	return float(w.length) / float(w.raw_len)


static func sight_height(w: Dictionary) -> float:
	return (float(w.raw_sight) - w.raw_grip.y) * scale_of(w)


static func muzzle_local(w: Dictionary) -> Vector3:
	var raw := Vector3.ZERO
	match str(w.id):
		"pistol": raw = Vector3(0.0, 0.0875, -0.2005)
		"ak47": raw = Vector3(0.0, 0.082, -0.654)
		"sniper": raw = Vector3(0.0, 0.099, -0.92)
	return raw * (float(w.length) / float(w.raw_len))


## Loads the baked Riposte weapon scene (barrel along -Z, origin at the grip),
## scales it to a target length and returns a holder with a "Muzzle" marker.
static func build_model(w: Dictionary, target_length := -1.0) -> Node3D:
	var holder := Node3D.new()
	holder.name = "Model"
	var length: float = target_length if target_length > 0.0 else float(w.length)
	var m: Node3D
	if str(w.id) == "ak47":
		# CC0 loafbrr_1 AK-47 shared with the first-person viewmodel; the
		# separate magazine is authored in gun space so it stays attached.
		var body: Mesh = load("res://assets/models/ak47_loaf_body.res")
		var mag: Mesh = load("res://assets/models/ak47_loaf_mag.res")
		if body != null:
			m = Node3D.new()
			m.name = "AK47Loaf"
			m.set_meta("raw_len", float(w.raw_len))
			var bi := MeshInstance3D.new()
			bi.name = "Body"
			bi.mesh = body
			bi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			m.add_child(bi)
			if mag != null:
				var mgi := MeshInstance3D.new()
				mgi.name = "Magazine"
				mgi.mesh = mag
				mgi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				m.add_child(mgi)
		else:
			var res0: PackedScene = load(str(w.model))
			if res0:
				m = res0.instantiate()
	if m == null:
		var res: PackedScene = load(str(w.model))
		if res == null:
			return holder
		m = res.instantiate()
	var raw_len: float = float(m.get_meta("raw_len", w.raw_len))
	var s := length / maxf(raw_len, 0.001)
	m.scale = Vector3.ONE * s
	holder.add_child(m)
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = muzzle_local(w) * (length / float(w.length))
	holder.add_child(muzzle)
	return holder
