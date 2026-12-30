extends SceneTree
## Converts the CC0 OpenGameArt "High-poly AK-47" OBJ (92 parts) into a
## multi-material Godot mesh aligned to the Riposte AK-47 viewmodel gun space
## (barrel -Z, origin at grip, bbox matched to the old baked gun).
## Run: godot --headless --path dockside07 -s res://tools/build_ak47_highpoly.gd

const SRC := "res://assets/models/ak47_highpoly.obj"
const OUT := "res://assets/models/ak47_highpoly.res"
const S := 0.11033
const CX := 2.44
const CY := -1.366
const CZ := -0.1595
const YOFF := -0.2045

func _xform(v: Vector3) -> Vector3:
	return Vector3((v.x - CX) * S, (v.y - CY) * S + YOFF, v.z * S + CZ)

func _initialize() -> void:
	var f := FileAccess.open(SRC, FileAccess.READ)
	if f == null:
		push_error("cannot open " + SRC)
		quit(1)
		return
	var raw_verts: Array = []
	var faces: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("v "):
			var p := line.split(" ", false)
			raw_verts.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
		elif line.begins_with("f "):
			var p := line.split(" ", false)
			var idx: Array = []
			for k in range(1, p.size()):
				idx.append(int(p[k].split("/")[0]) - 1)
			for k in range(1, idx.size() - 1):
				faces.append([idx[0], idx[k], idx[k + 1]])
	var nv := raw_verts.size()
	var nf := faces.size()
	var verts := PackedVector3Array()
	verts.resize(nv)
	for i in nv:
		verts[i] = _xform(raw_verts[i])
	print("parsed verts=", nv, " tris=", nf)

	# connected components (original 92 parts)
	var parent := PackedInt32Array()
	parent.resize(nv)
	for i in nv:
		parent[i] = i
	for fc in faces:
		for k in range(1, 3):
			var a: int = fc[0]
			var b: int = fc[k]
			while parent[a] != a:
				parent[a] = parent[parent[a]]
				a = parent[a]
			while parent[b] != b:
				parent[b] = parent[parent[b]]
				b = parent[b]
			if a != b:
				parent[b] = a
	var comp_id := PackedInt32Array()
	comp_id.resize(nv)
	for i in nv:
		var a := i
		while parent[a] != a:
			parent[a] = parent[parent[a]]
			a = parent[a]
		comp_id[i] = a
	# component bounds (in transformed space)
	var comp_mn := {}
	var comp_mx := {}
	var comp_fc := {}
	for fc in faces:
		var r: int = comp_id[fc[0]]
		if not comp_mn.has(r):
			comp_mn[r] = raw_verts[fc[0]]
			comp_mx[r] = raw_verts[fc[0]]
			comp_fc[r] = 0
		comp_fc[r] += 1
		for k in 3:
			var p: Vector3 = raw_verts[fc[k]]
			var mn: Vector3 = comp_mn[r]
			var mx: Vector3 = comp_mx[r]
			comp_mn[r] = Vector3(minf(mn.x, p.x), minf(mn.y, p.y), minf(mn.z, p.z))
			comp_mx[r] = Vector3(maxf(mx.x, p.x), maxf(mx.y, p.y), maxf(mx.z, p.z))

	# face normals + vertex adjacency
	var fnorms: Array = []
	fnorms.resize(nf)
	var adj: Array = []
	adj.resize(nv)
	for i in nv:
		adj[i] = []
	for fi in nf:
		var fc: Array = faces[fi]
		var a: Vector3 = verts[fc[0]]
		var b: Vector3 = verts[fc[1]]
		var c: Vector3 = verts[fc[2]]
		var n := (b - a).cross(c - a).normalized()
		fnorms[fi] = n
		for k in 3:
			adj[fc[k]].append(fi)

	# classify components into materials
	# 0 wood, 1 bakelite grip, 2 dark steel, 3 polished bolt, 4 magazine
	var comp_mat := {}
	for r in comp_mn.keys():
		var mn: Vector3 = comp_mn[r]
		var mx: Vector3 = comp_mx[r]
		var sz := mx - mn
		var m := 2
		if mn.z > 1.95 and sz.y > 1.0:
			m = 0 # buttstock
		elif mn.z < -2.0 and mx.z < -0.8 and mn.y > 0.2 and mx.y < 1.0 and sz.x > 0.35:
			m = 0 # lower handguard
		elif mn.z < -2.0 and mx.z < -1.0 and mn.y > 0.8 and sz.x > 0.3 and sz.y < 0.5:
			m = 0 # upper handguard
		elif mn.z > 1.0 and mx.z < 2.1 and mn.y < -0.7 and sz.y > 0.8:
			m = 1 # pistol grip
		elif mx.x > 2.85 and mn.z < -0.5:
			m = 3 # bolt carrier + charging handle (right side)
		elif mn.y < -1.2 and sz.y > 1.5 and mx.z < 0.6:
			m = 4 # curved magazine
		comp_mat[r] = m

	# build surfaces with edge-split smooth normals
	var groups: Array = [[], [], [], [], []]
	var vkeys: Array = [{}, {}, {}, {}, {}]
	var gverts: Array = [[], [], [], [], []]
	var gnorms: Array = [[], [], [], [], []]
	var gidx: Array = [[], [], [], [], []]
	for fi in nf:
		var fc: Array = faces[fi]
		var mat: int = comp_mat[comp_id[fc[0]]]
		var fn: Vector3 = fnorms[fi]
		for k in 3:
			var vi: int = fc[k]
			var acc := Vector3.ZERO
			for gi in adj[vi]:
				var gn: Vector3 = fnorms[gi]
				if fn.dot(gn) > 0.42:
					acc += gn
			var n := (acc.normalized() if acc.length_squared() > 0.0001 else fn)
			var key := "%d|%d|%d|%d" % [vi, int(round(n.x * 24.0)), int(round(n.y * 24.0)), int(round(n.z * 24.0))]
			var map: Dictionary = vkeys[mat]
			var idx: int
			if map.has(key):
				idx = map[key]
			else:
				idx = gverts[mat].size()
				map[key] = idx
				gverts[mat].append(verts[vi])
				gnorms[mat].append(n)
			gidx[mat].append(idx)

	var wtex: Texture2D = load("res://assets/textures/ak47_wood.png")
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_texture = wtex
	wood_mat.albedo_color = Color(0.48, 0.42, 0.35)
	wood_mat.uv1_triplanar = true
	wood_mat.uv1_scale = Vector3(2.2, 2.2, 2.2)
	wood_mat.uv1_triplanar_sharpness = 2.0
	wood_mat.roughness = 0.52
	wood_mat.metallic = 0.0
	wood_mat.metallic_specular = 0.5

	var bakelite_mat := StandardMaterial3D.new()
	bakelite_mat.albedo_texture = wtex
	bakelite_mat.albedo_color = Color(0.38, 0.27, 0.20)
	bakelite_mat.uv1_triplanar = true
	bakelite_mat.uv1_scale = Vector3(3.5, 3.5, 3.5)
	bakelite_mat.uv1_triplanar_sharpness = 2.0
	bakelite_mat.roughness = 0.30
	bakelite_mat.metallic = 0.05
	bakelite_mat.metallic_specular = 0.55

	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.020, 0.023, 0.032)
	steel_mat.roughness = 0.42
	steel_mat.metallic = 0.55
	steel_mat.metallic_specular = 0.5

	var bolt_mat := StandardMaterial3D.new()
	bolt_mat.albedo_color = Color(0.30, 0.31, 0.34)
	bolt_mat.roughness = 0.24
	bolt_mat.metallic = 0.85
	bolt_mat.metallic_specular = 0.6

	var mag_mat := StandardMaterial3D.new()
	mag_mat.albedo_color = Color(0.016, 0.018, 0.025)
	mag_mat.roughness = 0.48
	mag_mat.metallic = 0.50
	mag_mat.metallic_specular = 0.5

	var mats: Array = [wood_mat, bakelite_mat, steel_mat, bolt_mat, mag_mat]
	var mesh := ArrayMesh.new()
	for mi in 5:
		var gv: Array = gverts[mi]
		if gv.is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(gv)
		arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(gnorms[mi])
		arr[Mesh.ARRAY_INDEX] = PackedInt32Array(gidx[mi])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mats[mi])
		print("surface ", mi, " verts=", gv.size(), " tris=", gidx[mi].size() / 3)
	mesh.set_meta("source", "High-poly AK-47 by Lamoot, CC0, OpenGameArt.org")
	var err := ResourceSaver.save(mesh, OUT, ResourceSaver.FLAG_COMPRESS)
	print("saved ", OUT, " err=", err)
	quit()
