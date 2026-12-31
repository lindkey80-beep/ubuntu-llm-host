extends Node3D
## Weapons (pistol / AK-47 / AWM sniper), animated bot opponent, health and score.

const WA = preload("res://scripts/weapon_assets.gd")
const CharacterModel = preload("res://scripts/character_model.gd")
const ViewModel = preload("res://scripts/viewmodel.gd")

var main: Node
var bot: CharacterBody3D
var bot_model: Node3D
var bot_flash: Node3D
var viewmodel: Node3D
var _sfx_streams: Dictionary = {}
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_next := 0
var _shot_played := false
# --- aim assist (configured from settings.gd) ---
var aim_assist_level := 2        # 0 off, 1 mild, 2 normal, 3 strong
var aim_assist_mode := "both"    # both / sticky / snap
var aim_assist_target := "auto"  # auto / body / head
var aim_assist_range := 20.0
var aim_assist_ads_only := false
var assist_locked := false
var _assist_angle := 99.0
var _assist_cone := 0.0
var weapon := 0  # 0 pistol, 1 AK-47, 2 AWM sniper
var scoped := false
var scope_alpha := 0.0  # 0..1 sniper ocular mask blend driven by the eased ADS weight
var base_fov := 80.0
var zooms := [64.0, 52.0, 18.0]
var ammo: Array[int] = [12, 30, 5]
var reserve: Array[int] = [60, 90, 25]
var hp := 100
var bot_hp := 100
var score := [0, 0]
var level := 1  # 0 easy, 1 normal, 2 hard
var trigger := false
var hit_t := 0.0
var _cool := 0.0
var _reload := 0.0
var _draw := 0.0
var _bot_cool := 0.0
var _bot_flash_t := 0.0
var _bot_dead_t := 0.0
var _seen := 0.0
var _trail: Array[Vector3] = []
var _trail_t := 0.0
var _strafe := 1.0
var _strafe_t := 0.0
var _prev_fire := false
var _recoil_shake := 0.0


func setup(m: Node) -> void:
	main = m
	# --- first-person viewmodel on the camera ---
	viewmodel = ViewModel.new()
	viewmodel.name = "ViewModel"
	main.cam.add_child(viewmodel)
	viewmodel.setup()
	viewmodel.set_team(main.team)
	for n in ["pistol_fire", "ak47_fire", "sniper_fire", "reload", "empty"]:
		var path := "res://assets/sounds/%s.wav" % n
		if ResourceLoader.exists(path):
			_sfx_streams[n] = load(path)
	for i in 8:
		var pl := AudioStreamPlayer.new()
		pl.name = "Sfx%d" % i
		pl.volume_db = -4.0
		add_child(pl)
		_sfx_players.append(pl)
	# --- animated bot ---
	bot = CharacterBody3D.new()
	bot.name = "Bot"
	add_child(bot)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.38
	cap.height = 1.8
	col.shape = cap
	bot.add_child(col)
	bot_model = CharacterModel.new()
	bot_model.name = "Model"
	bot_model.position = Vector3(0.0, -0.9, 0.0)
	bot_model.rotation.y = PI
	bot.add_child(bot_model)
	bot_model.setup("bot", "BRAVO")
	bot_model.attach_weapon("ak47")
	var mz: Node3D = bot_model.muzzle_node()
	if mz:
		bot_flash = _make_flash(1.0)
		bot_flash.visible = false
		mz.add_child(bot_flash)
	reset()


func _make_flash(scale_f: float) -> Node3D:
	# Additive billboard star: only the bright star pixels add light, so it never
	# shows up as a solid/orange card from any viewing angle.
	var root := Node3D.new()
	var tex: Texture2D = load("res://assets/textures/riposte_flashF.png")
	var cells := [Vector2(0.0, 0.0), Vector2(0.5, 0.5)]
	var sizes := [0.34, 0.23]
	for i in 2:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2.ONE * float(sizes[i]) * scale_f
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_texture = tex
		m.albedo_color = Color(1.0, 0.93, 0.78)
		m.uv1_scale = Vector3(0.5, 0.5, 1.0)
		m.uv1_offset = Vector3(cells[i].x, cells[i].y, 0.0)
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		m.disable_fog = true
		qm.material = m
		q.mesh = qm
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q.position = Vector3(0.0, 0.0, -0.02 * i)
		root.add_child(q)
	return root


func reset() -> void:
	hp = 100
	bot_hp = 100
	weapon = 0
	scoped = false
	ammo = [12, 30, 5]
	reserve = [60, 90, 25]
	_reload = 0.0
	_draw = 0.0
	_cool = 0.0
	_bot_dead_t = 0.0
	_seen = 0.0
	_prev_fire = false
	_trail.clear()
	if viewmodel:
		viewmodel.set_weapon("pistol", false)
	if main.player_model:
		main.player_model.attach_weapon("pistol")
	_respawn_bot()


func _respawn_bot() -> void:
	bot_hp = 100
	bot.visible = true
	bot.position = main.SPAWN_BRAVO if main.team == "ALPHA" else main.SPAWN_ALPHA
	bot.velocity = Vector3.ZERO
	var bot_team := "BRAVO" if main.team == "ALPHA" else "ALPHA"
	bot_model.set_team(bot_team)
	bot_model.revive()


func _w() -> Dictionary:
	return WA.def_index(weapon)


func weapon_name() -> String:
	return _w().name


func weapon_id() -> String:
	return _w().id


func _sfx(n: String, pitch := 1.0) -> void:
	if not _sfx_streams.has(n) or _sfx_players.is_empty():
		return
	var pl := _sfx_players[_sfx_next]
	_sfx_next = (_sfx_next + 1) % _sfx_players.size()
	pl.stream = _sfx_streams[n]
	pl.pitch_scale = pitch
	pl.volume_db = -3.0 if n.ends_with("_fire") else -6.0
	pl.play()


func reload() -> void:
	if _draw > 0.0 or _reload > 0.0:
		return
	if ammo[weapon] < int(_w().mag) and reserve[weapon] > 0:
		var empty: bool = ammo[weapon] <= 0
		_reload = float(_w().get("reload_empty", _w().reload) if empty else _w().reload)
		scoped = false
		_sfx("reload")
		viewmodel.play_reload(empty)


func select_weapon(index: int) -> void:
	index = wrapi(index, 0, WA.WEAPONS.size())
	if index == weapon and _draw <= 0.0 and _reload <= 0.0:
		return
	weapon = index
	scoped = false
	_reload = 0.0
	_draw = 0.30
	viewmodel.set_weapon(_w().id)
	if main.player_model:
		main.player_model.attach_weapon(_w().id)


func swap() -> void:
	select_weapon((weapon + 1) % WA.WEAPONS.size())


func aim_assist_scale() -> float:
	if not assist_locked or aim_assist_mode == "snap":
		return 1.0
	var sticky: float = [0.0, 0.28, 0.42, 0.56][clampi(aim_assist_level, 0, 3)]
	var falloff: float = clampf(1.0 - _assist_angle / maxf(_assist_cone, 0.001), 0.0, 1.0)
	return 1.0 - sticky * (0.35 + 0.65 * falloff)


func _assist_aim_point() -> Vector3:
	var head := bot.global_position + Vector3(0.0, 0.66, 0.0)
	var body := bot.global_position + Vector3(0.0, 0.26, 0.0)
	match aim_assist_target:
		"head":
			return head
		"body":
			return body
	return head if scoped else body


func _update_aim_assist(delta: float) -> void:
	assist_locked = false
	if aim_assist_level <= 0 or _bot_dead_t > 0.0 or main.mode != "fp":
		return
	if aim_assist_ads_only and not (scoped or viewmodel.ads_weight > 0.5):
		return
	var cam_pos: Vector3 = main.cam.global_position
	var tgt := _assist_aim_point()
	var to := tgt - cam_pos
	var dist := to.length()
	if dist > aim_assist_range or dist < 0.4:
		return
	if not _sees(cam_pos, tgt):
		return
	var fwd: Vector3 = -main.cam.global_transform.basis.z
	var ang := fwd.angle_to(to.normalized())
	_assist_cone = [0.0, 0.28, 0.42, 0.55][clampi(aim_assist_level, 0, 3)]
	if ang > _assist_cone:
		return
	assist_locked = true
	_assist_angle = ang
	if aim_assist_mode == "sticky":
		return
	# magnetic pull toward the target point (stronger when aiming / firing)
	var firing: bool = trigger or (not main.touch_mode and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))
	if not (firing or scoped or viewmodel.ads_weight > 0.35):
		return
	var falloff: float = clampf(1.0 - ang / _assist_cone, 0.0, 1.0)
	var rate: float = [0.0, 0.9, 1.7, 2.7][clampi(aim_assist_level, 0, 3)]
	if firing:
		rate *= 1.5
	if aim_assist_mode == "both":
		rate *= 0.72
	var step: float = rate * (0.35 + 0.65 * falloff) * delta
	var dn := to / dist
	var want_yaw: float = atan2(-dn.x, -dn.z)
	var want_pitch: float = asin(clampf(dn.y, -1.0, 1.0))
	var dyaw: float = clampf(wrapf(want_yaw - main.yaw, -PI, PI), -step, step)
	var dpitch: float = clampf(want_pitch - main.pitch, -step, step)
	main.yaw += dyaw
	main.pitch = clampf(main.pitch + dpitch, -1.45, 1.45)


func add_look(amount: Vector2) -> void:
	if viewmodel:
		viewmodel.add_look(amount)




func on_player_team_changed() -> void:
	if viewmodel:
		viewmodel.set_team(main.team)
	if bot_model:
		bot_model.set_team("BRAVO" if main.team == "ALPHA" else "ALPHA")


func _ray(from: Vector3, to: Vector3, skip: CollisionObject3D) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [skip.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(q)


func _sees(from: Vector3, to: Vector3) -> bool:
	var h := _ray(from, to, bot)
	return h.is_empty() or h.collider == main.player


func _process(delta: float) -> void:
	if viewmodel:
		viewmodel.visible = main.mode == "fp" and not main.menu.is_open()
		if viewmodel.visible:
			var pv: Vector3 = main.player.velocity
			viewmodel.update(delta, Vector2(pv.x, pv.z).length(), main.player.is_on_floor())


func _physics_process(delta: float) -> void:
	if main.mode != "fp":
		scoped = false
	viewmodel.ads_target = scoped and _reload <= 0.0 and _draw <= 0.0
	var aw: float = viewmodel.ads_eased()
	var zoom: float = zooms[clampi(weapon, 0, zooms.size() - 1)]
	# Camera zoom follows the eased ADS blend (Riposte vmFovAt): the scope-in zoom and the
	# ocular mask close together, and opening back up is just as smooth.
	main.cam.fov = lerpf(main.cam.fov, lerpf(base_fov, zoom, aw), minf(delta * 26.0, 1.0))
	if weapon == 2:
		scope_alpha = smoothstep(0.35, 0.97, aw)
	else:
		scope_alpha = 0.0
	if bot_flash:
		bot_flash.visible = _bot_flash_t > 0.0 and _bot_dead_t <= 0.0
	if not main._is_captured() or main.menu.is_open() or main.hud.editing or main.mode == "free":
		return
	_cool -= delta
	_bot_cool -= delta
	_bot_flash_t -= delta
	hit_t -= delta
	_draw = maxf(_draw - delta, 0.0)
	if _bot_dead_t > 0.0:
		_bot_dead_t -= delta
		if _bot_dead_t <= 0.0:
			_respawn_bot()
	if _reload > 0.0:
		_reload -= delta
		if _reload <= 0.0:
			var need: int = int(_w().mag) - ammo[weapon]
			var take: int = mini(need, reserve[weapon])
			ammo[weapon] += take
			reserve[weapon] -= take
	# --- aim assist (updates lock + snap, sticky handled in add_look) ---
	_update_aim_assist(delta)
	# --- firing ---
	var firing: bool = trigger or (not main.touch_mode and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))
	var pressed: bool = firing and not _prev_fire
	_prev_fire = firing
	var can_fire: bool = _cool <= 0.0 and _reload <= 0.0 and _draw <= 0.0
	if can_fire and ((_w().auto and firing) or (not _w().auto and pressed)):
		_shoot()
	# --- bot ---
	if _bot_dead_t <= 0.0:
		_update_bot(delta)


func _update_bot(delta: float) -> void:
	var player: CharacterBody3D = main.player
	_trail_t -= delta
	if _trail_t <= 0.0:
		_trail_t = 0.4
		_trail.append(player.position)
		if _trail.size() > 60:
			_trail.pop_front()
	var eye := bot.position + Vector3(0, 0.6, 0)
	var sees := _sees(eye, player.position + Vector3(0, 0.3, 0))
	var goal := player.position
	if not sees:
		for i in range(_trail.size() - 1, -1, -1):
			if _sees(eye, _trail[i]):
				goal = _trail[i]
				break
	var to := goal - bot.position
	to.y = 0.0
	if to.length() > 0.1:
		bot.rotation.y = lerp_angle(bot.rotation.y, atan2(-to.x, -to.z), delta * 8.0)
	_strafe_t -= delta
	if _strafe_t <= 0.0 or bot.is_on_wall():
		_strafe_t = randf_range(0.6, 1.6)
		_strafe = -_strafe
	var dir := to.normalized()
	var side := dir.cross(Vector3.UP) * _strafe
	if sees:
		dir = side + dir * (1.0 if to.length() > 12.0 else (-0.7 if to.length() < 5.0 else 0.0))
	elif bot.is_on_wall():
		dir += side * 1.5
	var speed: float = [2.8, 3.8, 4.8][level]
	var v := dir.normalized() * speed
	bot.velocity.x = v.x
	bot.velocity.z = v.z
	if bot.is_on_floor():
		bot.velocity.y = 6.0 if (bot.is_on_wall() and not sees) else 0.0
	else:
		bot.velocity.y -= main.GRAVITY * delta
	bot.move_and_slide()
	var wv := Vector3(bot.velocity.x, 0.0, bot.velocity.z)
	var bot_speed := wv.length()
	var local_v := bot_model.global_transform.basis.inverse() * wv
	bot_model.update_locomotion(bot_speed, bot.is_on_floor(), bot.velocity.y, local_v)
	if bot.position.y < -6.0:
		_respawn_bot()

	# reaction delay, then imperfect aim
	_seen = _seen + delta if sees else 0.0
	if _seen > [0.9, 0.55, 0.3][level] and _bot_cool <= 0.0:
		_bot_cool = [0.7, 0.5, 0.32][level]
		_bot_flash_t = 0.06
		_sfx("ak47_fire", 0.9)
		if bot_flash:
			bot_flash.rotation.z = randf() * TAU
		var chance: float = [0.25, 0.4, 0.6][level] * clampf(14.0 / maxf(to.length(), 1.0), 0.35, 1.0)
		if randf() < chance:
			hp -= 9
			if hp <= 0:
				hp = 0
				score[1] += 1
				main._respawn(main.team)
				reset()


func _shoot() -> void:
	if ammo[weapon] <= 0:
		_sfx("empty")
		reload()
		return
	var w := _w()
	ammo[weapon] -= 1
	match str(w.id):
		"pistol": _sfx("pistol_fire", randf_range(0.96, 1.04))
		"ak47": _sfx("ak47_fire", randf_range(0.95, 1.03))
		"sniper": _sfx("sniper_fire", randf_range(0.97, 1.02))
	_cool = float(w.interval)
	viewmodel.play_fire()
	viewmodel.kick(float(w.kick))
	viewmodel.trigger_flash()
	main.add_recoil(float(w.cam_kick), randf_range(-0.35, 0.35) * float(w.cam_kick))
	var from: Vector3 = main.cam.global_position
	var aim: Vector3 = -main.cam.global_transform.basis.z
	var h := _ray(from, from + aim * 90.0, main.player)
	if not h.is_empty() and h.collider == bot:
		hit_t = 0.15
		var head: bool = h.position.y > bot.position.y + 0.50
		bot_hp -= int(w.head) if head else int(w.damage)
		if bot_hp <= 0:
			bot_hp = 0
			score[0] += 1
			bot_model.play_death()
			_bot_dead_t = 1.1
			viewmodel.ads_target = false
			scoped = false
