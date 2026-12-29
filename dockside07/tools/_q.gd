extends SceneTree

func _initialize() -> void:
	_run()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(path)

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main = scene.instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(12)
	main.test_capture = true
	await _frames(4)

	var cb = main.combat
	var vm = cb.viewmodel
	var shots := ["pistol", "pistol_ads", "ak47", "ak47_ads", "sniper", "sniper_ads_mid", "scope", "scope_unwind"]

	# --- hip / ads stills ---
	main.cam.fov = cb.base_fov
	await _shot("/tmp/opencode/h_pistol.png")

	cb.select_weapon(0)
	cb._draw = 0.0
	cb.scoped = true
	await _frames(30)
	await _shot("/tmp/opencode/h_pistol_ads.png")

	cb.scoped = false
	cb.select_weapon(1)
	cb._draw = 0.0
	await _frames(18)
	await _shot("/tmp/opencode/h_ak47.png")

	cb.scoped = true
	await _frames(30)
	await _shot("/tmp/opencode/h_ak47_ads.png")

	cb.scoped = false
	cb.select_weapon(2)
	cb._draw = 0.0
	await _frames(18)
	await _shot("/tmp/opencode/h_sniper.png")

	# deterministic mid scope-in frame: freeze combat sim, pose the rig directly
	cb.set_physics_process(false)
	cb.scoped = true
	vm.ads_target = true
	vm.ads_weight = 0.52
	cb.scope_alpha = smoothstep(0.35, 0.97, vm.ads_eased())
	main.cam.fov = lerpf(cb.base_fov, cb.zooms[2], vm.ads_eased())
	cb.set_process(false)
	vm.update(0.0, 0.0, true)
	await _frames(4)
	await _shot("/tmp/opencode/h_sniper_ads_mid.png")

	# full scope
	vm.ads_weight = 1.0
	cb.scope_alpha = 1.0
	main.cam.fov = cb.zooms[2]
	vm.update(0.0, 0.0, true)
	await _frames(4)
	await _shot("/tmp/opencode/h_scope.png")

	# half-open scope during unscope
	vm.ads_target = false
	vm.ads_weight = 0.62
	cb.scope_alpha = smoothstep(0.35, 0.97, vm.ads_eased())
	main.cam.fov = lerpf(cb.base_fov, cb.zooms[2], vm.ads_eased())
	vm.update(0.0, 0.0, true)
	await _frames(4)
	await _shot("/tmp/opencode/h_scope_unwind.png")

	print("QA DONE")
	quit()
