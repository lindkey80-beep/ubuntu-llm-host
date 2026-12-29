extends RefCounted
## Shared weapon table + GLB normaliser for DOCKSIDE 07.
##
## The three CC0 Quaternius gun GLBs (pistol, AK-47, AWM sniper) all share the
## same source layout: barrel along +X, up along +Y, modelled in raw units and
## centered on the model origin.  `build_model()` rotates them so the barrel
## points down -Z (Godot forward), scales them to a target length and shifts
## them so the grip sits at the parent origin.  The same helper is used for the
## first-person viewmodel, the third-person player and the bot's hand.

const WEAPONS := [
	{
		"id": "pistol", "name": "PISTOL", "short": "PST",
		"model": "res://assets/models/pistol.glb",
		"raw_len": 2.447, "raw_grip": Vector2(0.0, -0.12),
		"raw_sight": 0.71, "raw_muzzle": Vector2(2.10, 0.47),
		"length": 0.33,
		"mag": 12, "reserve": 60, "auto": false,
		"interval": 0.19, "reload": 1.25,
		"damage": 14, "head": 32,
		"ads_fov": 64.0, "scope": false,
		"hip_pos": Vector3(0.215, -0.190, -0.50),
		"hip_rot": Vector3(0.02, 0.05, -0.02),
		"ads_pos": Vector3(0.0, -0.118, -0.44),
		"ads_rot": Vector3(0.0, 0.0, 0.0),
		"kick": 0.75, "cam_kick": 0.018,
	},
	{
		"id": "ak47", "name": "AK-47", "short": "AK",
		"model": "res://assets/models/ak47.glb",
		"raw_len": 5.422, "raw_grip": Vector2(1.0, -0.28),
		"raw_sight": 0.85, "raw_muzzle": Vector2(3.82, 0.69),
		"length": 0.86,
		"mag": 30, "reserve": 90, "auto": true,
		"interval": 0.105, "reload": 2.0,
		"damage": 14, "head": 32,
		"ads_fov": 52.0, "scope": false,
		"hip_pos": Vector3(0.300, -0.255, -0.58),
		"hip_rot": Vector3(0.02, 0.06, -0.035),
		"ads_pos": Vector3(0.0, -0.191, -0.62),
		"ads_rot": Vector3(0.0, 0.0, 0.0),
		"kick": 1.0, "cam_kick": 0.026,
	},
	{
		"id": "sniper", "name": "AWM SNIPER", "short": "AWM",
		"model": "res://assets/models/sniper.glb",
		"raw_len": 6.336, "raw_grip": Vector2(-0.15, 0.05),
		"raw_sight": 0.79, "raw_muzzle": Vector2(3.98, 0.56),
		"length": 1.12,
		"mag": 5, "reserve": 25, "auto": false,
		"interval": 1.15, "reload": 2.4,
		"damage": 70, "head": 150,
		"ads_fov": 18.0, "scope": true,
		"hip_pos": Vector3(0.270, -0.235, -0.60),
		"hip_rot": Vector3(0.02, 0.05, -0.04),
		"ads_pos": Vector3(0.0, -0.131, -0.40),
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
	var s := scale_of(w)
	return Vector3(
		0.0,
		(float(w.raw_muzzle.y) - w.raw_grip.y) * s,
		-(float(w.raw_muzzle.x) - w.raw_grip.x) * s
	)


## Loads the GLB and returns a holder whose origin is the weapon grip,
## whose barrel points along -Z and whose up axis is +Y.
static func build_model(w: Dictionary, target_length := -1.0) -> Node3D:
	var glb: Node3D = load(w.model).instantiate()
	var length: float = target_length if target_length > 0.0 else float(w.length)
	var s := length / float(w.raw_len)
	glb.rotation.y = PI * 0.5
	glb.scale = Vector3.ONE * s
	glb.position = Vector3(0.0, -w.raw_grip.y * s, w.raw_grip.x * s)
	var holder := Node3D.new()
	holder.name = "Model"
	holder.add_child(glb)
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = muzzle_local(w) * (length / float(w.length))
	holder.add_child(muzzle)
	# softly tuned materials: keep the flat low-poly Quaternius palette but make
	# metal read better under the bright arena sun.
	for mi in glb.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst: MeshInstance3D = mi
		for si in mesh_inst.mesh.get_surface_count():
			var mat := mesh_inst.mesh.surface_get_material(si)
			if mat is StandardMaterial3D:
				var m: StandardMaterial3D = mat.duplicate()
				m.roughness = clampf(m.roughness, 0.42, 0.78)
				if m.albedo_color.get_luminance() > 0.5:
					m.albedo_color = m.albedo_color.darkened(0.18)
				mesh_inst.set_surface_override_material(si, m)
	return holder
