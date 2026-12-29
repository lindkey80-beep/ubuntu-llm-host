extends SceneTree
const WA = preload("res://scripts/weapon_assets.gd")

func _init() -> void:
	for w in WA.WEAPONS:
		var m: Node3D = WA.build_model(w)
		var glb: Node3D = m.get_child(0)
		var gxf: Transform3D = glb.transform
		var slices := {}
		var minv := Vector3(9, 9, 9)
		var maxv := Vector3(-9, -9, -9)
		for mi in m.find_children("*", "MeshInstance3D", true, false):
			var mesh_inst: MeshInstance3D = mi
			var xf: Transform3D = gxf * mesh_inst.transform
			for si in mesh_inst.mesh.get_surface_count():
				var arr: Array = mesh_inst.mesh.surface_get_arrays(si)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				for v in verts:
					var p: Vector3 = xf * v
					if p.z < 0.0 and p.z > -0.9:
						minv = minv.min(p)
						maxv = maxv.max(p)
						var k := int(floor(-p.z * 20.0))
						if not slices.has(k):
							slices[k] = [9.0, -9.0, 9.0, -9.0]
						var s: Array = slices[k]
						s[0] = minf(s[0], p.y)
						s[1] = maxf(s[1], p.y)
						s[2] = minf(s[2], p.x)
						s[3] = maxf(s[3], p.x)
						slices[k] = s
		print("=== ", w.id, " bounds ", minv, " .. ", maxv)
		var keys: Array = slices.keys()
		keys.sort()
		for k in keys:
			if int(k) >= 0 and int(k) <= 30:
				var s: Array = slices[k]
				print("  z=-%.2f  y[%.3f, %.3f]  x[%.3f, %.3f]" % [float(k) * 0.05 + 0.025, s[0], s[1], s[2], s[3]])
		m.queue_free()
	quit()
