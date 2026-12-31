extends Node3D
## DOCKSIDE 07 — playable capsule validation rig + HUD.
##
## First person by default. V toggles the third-person capsule view,
## TAB detaches a free-fly inspection camera, R respawns, T swaps spawn side.
## On touch devices (Android/iOS/browser) an on-screen joystick, drag-look and
## JUMP / SPRINT / VIEW / RESET buttons replace mouse and keyboard.

const ARENA_SCENE := "res://scenes/arena.tscn"
const HUD_SCRIPT := "res://scripts/hud.gd"
const CharacterModel = preload("res://scripts/character_model.gd")

const GRAVITY := 18.0
const JUMP_V := 6.5
const WALK_SPEED := 5.6
const SPRINT_SPEED := 7.7
const AIR_ACCEL := 24.0
const GROUND_ACCEL := 75.0
const SPAWN_ALPHA := Vector3(0.0, 0.95, 14.5)
const SPAWN_BRAVO := Vector3(0.0, 0.95, -14.5)
const TEAM_ORANGE := Color("#e8702c")
const TEAM_TEAL := Color("#1aa6a8")
const CROSS_ACCENT := Color("#f6bb2e")

var player: CharacterBody3D
var player_model: Node3D
var head: Node3D
var cam: Camera3D
var free_cam: Camera3D
var hud: Control
var menu: Control
var combat: Node3D
var _fingers := {}
var ads_mode := "hold"       # hold (default) or toggle, set from Settings
var ads_sens := [1.0, 1.0]  # pistol/rifle, sniper
var recoil := Vector2.ZERO  # camera kick (pitch, yaw), decays to zero
var _edit_key := ""
var look_scale := 1.0
var team := "ALPHA"
var mode := "fp"            # fp | tp | free
var yaw := 0.0
var pitch := 0.0
var free_yaw := 0.0
var free_pitch := 0.0
var free_pos := Vector3.ZERO
var mouse_sensitivity := 0.0022
var _free_vel := Vector3.ZERO
var test_capture := false   # QA hook: lets headless physics tests drive the player

# ---- touch / mobile controls ----
var touch_mode := false
var touch_deployed := false
var touch_joystick := Vector2.ZERO   # screen-space vector, x right, y down, length 0..1
var touch_joy_active := false
var touch_sprint := false
var touch_jump := false
var _touch_move_id := -1
var _touch_look_id := -1
var _touch_jump_id := -1
var _touch_joy_origin := Vector2.ZERO
var _touch_look_last := Vector2.ZERO
const TOUCH_LOOK_SENS := 0.0052


func _ready() -> void:
	add_child(load(ARENA_SCENE).instantiate())
	_build_player()
	_build_hud()
	menu = load("res://scripts/settings.gd").new()
	hud.get_parent().add_child(menu)
	menu.setup(self)
	_respawn("ALPHA")
	combat = load("res://scripts/combat.gd").new()
	add_child(combat)
	combat.setup(self)
	menu.apply()
	player_model.visible = false
	touch_mode = OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or (OS.has_feature("web") and DisplayServer.is_touchscreen_available())
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _build_player() -> void:
	player = CharacterBody3D.new()
	player.name = "CapsulePlayer"
	player.floor_max_angle = deg_to_rad(46.0)
	player.floor_snap_length = 0.3
	player.floor_stop_on_slope = true
	player.safe_margin = 0.02
	add_child(player)

	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.8
	var col := CollisionShape3D.new()
	col.shape = shape
	player.add_child(col)

	# animated low-poly operator (shown in third-person and free-cam)
	player_model = CharacterModel.new()
	player_model.name = "PlayerModel"
	player_model.position = Vector3(0.0, -0.9, 0.0)
	player_model.rotation.y = PI
	player.add_child(player_model)
	player_model.setup("player", team)

	head = Node3D.new()
	head.name = "Head"
	head.position = Vector3(0.0, 0.68, 0.0)
	player.add_child(head)
	cam = Camera3D.new()
	cam.name = "PlayerCamera"
	cam.fov = 80.0
	cam.near = 0.06
	cam.far = 260.0
	cam.current = true
	head.add_child(cam)

	free_cam = Camera3D.new()
	free_cam.name = "FreeCam"
	free_cam.fov = 70.0
	free_cam.near = 0.06
	free_cam.far = 300.0
	add_child(free_cam)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUDLayer"
	add_child(layer)
	hud = Control.new()
	hud.name = "HUD"
	hud.set_script(load(HUD_SCRIPT))
	layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _is_captured() -> bool:
	return test_capture or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or (touch_mode and touch_deployed)


func release_touches() -> void:
	_fingers.clear()
	_touch_move_id = -1
	touch_joy_active = false
	touch_joystick = Vector2.ZERO
	_update_held()


func _apply_look(amount: Vector2) -> void:
	amount *= look_scale
	if combat and combat.scoped:
		amount *= cam.fov / combat.base_fov * ads_sens[1 if combat.weapon == 2 else 0]
	if combat and mode == "fp":
		amount *= combat.aim_assist_scale()
	if mode == "free":
		free_yaw -= amount.x
		free_pitch = clampf(free_pitch - amount.y, -1.45, 1.45)
	else:
		yaw -= amount.x
		pitch = clampf(pitch - amount.y, -1.45, 1.45)
		if combat:
			combat.add_look(amount)


func add_recoil(pitch_kick: float, yaw_kick: float) -> void:
	recoil.x = minf(recoil.x + pitch_kick, 0.24)
	recoil.y = clampf(recoil.y + yaw_kick, -0.12, 0.12)


func _btn_hit(pos: Vector2, b: Dictionary) -> bool:
	var c: Vector2 = b.c
	return pos.distance_to(c) <= float(b.r) + 14.0


func _touch_view() -> void:
	if mode == "free":
		_set_mode("fp")
	elif mode == "tp":
		_set_mode("fp")
	else:
		_set_mode("tp")


func _handle_touch(e: InputEventScreenTouch) -> void:
	if not touch_mode:
		touch_mode = true
		touch_deployed = false
	if not touch_deployed:
		if e.pressed:
			# tapping anywhere dismisses the deploy card
			touch_deployed = true
		return
	# every finger is tracked on its own, so any number can act at once
	_lift(e.index)
	if not e.pressed:
		return
	var lay: Dictionary = hud.touch_layout()
	var role := "look"
	for k in ["fire", "jump", "scope", "swap", "reload", "sprint", "view", "respawn"]:
		if _btn_hit(e.position, lay[k]):
			role = k
			break
	var zone: Rect2 = lay.joy_zone
	if role == "look" and _touch_move_id == -1 and zone.has_point(e.position):
		role = "move"
		_touch_move_id = e.index
		_touch_joy_origin = e.position
		touch_joy_active = true
	_fingers[e.index] = {"role": role, "last": e.position}
	match role:
		"scope":
			if ads_mode == "toggle":
				combat.scoped = not combat.scoped
			else:
				combat.scoped = true
		"swap": combat.swap()
		"reload": combat.reload()
		"sprint": touch_sprint = not touch_sprint
		"view": _touch_view()
		"respawn": _respawn(team)
	_update_held()


func _lift(index: int) -> void:
	if index == _touch_move_id:
		_touch_move_id = -1
		touch_joy_active = false
		touch_joystick = Vector2.ZERO
	var was_scope: bool = _fingers.has(index) and str(_fingers[index].get("role", "")) == "scope"
	_fingers.erase(index)
	if was_scope and ads_mode == "hold" and combat:
		var still_scope := false
		for f in _fingers.values():
			if str(f.get("role", "")) == "scope":
				still_scope = true
				break
		if not still_scope:
			combat.scoped = false
	_update_held()


func _update_held() -> void:
	touch_jump = false
	var firing := false
	for f in _fingers.values():
		touch_jump = touch_jump or f.role == "jump"
		firing = firing or f.role == "fire"
	if combat:
		combat.trigger = firing


func _handle_drag(e: InputEventScreenDrag) -> void:
	if not touch_mode or not touch_deployed or not _fingers.has(e.index):
		return
	if e.index == _touch_move_id:
		var lay: Dictionary = hud.touch_layout()
		var radius := maxf(float(lay.joy_radius) - 12.0, 16.0)
		var v: Vector2 = ((e.position - _touch_joy_origin) / radius).limit_length(1.0)
		touch_joystick = Vector2.ZERO if v.length() < 0.14 else v
		return
	# any other finger aims, including one holding a button
	var f: Dictionary = _fingers[e.index]
	_apply_look((e.position - f.last) * TOUCH_LOOK_SENS)
	f.last = e.position


func _respawn(which: String) -> void:
	team = which
	if team == "ALPHA":
		player.position = SPAWN_ALPHA
		yaw = 0.0
	else:
		player.position = SPAWN_BRAVO
		yaw = PI
	pitch = 0.0
	recoil = Vector2.ZERO
	player.velocity = Vector3.ZERO
	if player_model:
		player_model.set_team(team)
	if combat and combat.has_method("on_player_team_changed"):
		combat.on_player_team_changed()
	if mode == "free":
		_set_mode("fp")


func _set_mode(m: String) -> void:
	if m == mode:
		return
	if m == "free":
		free_yaw = yaw
		free_pitch = pitch
		free_pos = cam.global_position
		_free_vel = Vector3.ZERO
		mode = "free"
		free_cam.current = true
	else:
		mode = m
		cam.current = true
		player_model.visible = (mode != "fp")
		head.visible = true
	if mode == "tp":
		cam.position = Vector3(0.0, 0.24, 3.25)
		cam.near = 0.1
	else:
		cam.position = Vector3.ZERO
		cam.near = 0.06


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.physical_keycode == KEY_O:
		menu.toggle()
		return
	if menu.is_open():
		return
	if hud.editing:
		if event is InputEventScreenTouch or (event is InputEventMouseButton and not touch_mode):
			_edit_key = hud.pick(event.position) if event.pressed else ""
			if _edit_key != "":
				hud.selected = _edit_key
			if not event.pressed:
				hud.save_layout()
		elif (event is InputEventScreenDrag or (event is InputEventMouseMotion and not touch_mode)) and _edit_key != "":
			hud.move_control(_edit_key, event.relative)
		return
	if event is InputEventKey and event.pressed and not event.echo and _is_captured():
		if event.physical_keycode == KEY_1:
			combat.select_weapon(0)
			return
		if event.physical_keycode == KEY_2:
			combat.select_weapon(1)
			return
		if event.physical_keycode == KEY_3:
			combat.select_weapon(2)
			return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_Q:
		combat.swap()
		return
	if event is InputEventMouseButton and event.pressed and not touch_mode and _is_captured():
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			combat.select_weapon(combat.weapon - 1)
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			combat.select_weapon(combat.weapon + 1)
			return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not touch_mode:
		if ads_mode == "toggle":
			if event.pressed:
				combat.scoped = not combat.scoped
		else:
			combat.scoped = event.pressed
		return
	if event is InputEventKey and event.pressed and event.physical_keycode == KEY_G:
		combat.reload()
		return
	if event is InputEventScreenTouch:
		_handle_touch(event)
		return
	if event is InputEventScreenDrag:
		_handle_drag(event)
		return
	if event is InputEventMouseMotion and _is_captured() and not touch_mode:
		_apply_look(event.relative * mouse_sensitivity)
		return
	if event is InputEventMouseButton and event.pressed:
		if not _is_captured() and not touch_mode and event.button_index == MOUSE_BUTTON_LEFT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_V:
				if _is_captured():
					if mode == "free":
						_set_mode("fp")
					else:
						_set_mode("tp" if mode == "fp" else "fp")
			KEY_TAB:
				if _is_captured():
					_set_mode("fp" if mode == "free" else "free")
			KEY_R:
				_respawn(team)
			KEY_T:
				_respawn("BRAVO" if team == "ALPHA" else "ALPHA")
			KEY_H:
				hud.state.hud_hidden = not bool(hud.state.hud_hidden)
				hud.visible = not bool(hud.state.hud_hidden)
			KEY_F1:
				hud.state.hud_hidden = not bool(hud.state.hud_hidden)
				hud.visible = not bool(hud.state.hud_hidden)


func _physics_process(delta: float) -> void:
	if combat and ads_mode == "hold" and not touch_mode:
		# hold-to-ADS stays in sync even if a menu opens or focus changes mid-hold
		combat.scoped = Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) and _is_captured() and not menu.is_open() and mode == "fp"
	if mode == "free" or not _is_captured():
		# keep the capsule grounded and still while inspecting
		player.velocity.x = move_toward(player.velocity.x, 0.0, GROUND_ACCEL * delta)
		player.velocity.z = move_toward(player.velocity.z, 0.0, GROUND_ACCEL * delta)
		if not player.is_on_floor():
			player.velocity.y -= GRAVITY * delta
		else:
			player.velocity.y = 0.0
		player.move_and_slide()
		return

	var inp := Vector3.ZERO
	if touch_mode and touch_deployed:
		inp.x += touch_joystick.x
		inp.z += touch_joystick.y
	if Input.is_physical_key_pressed(KEY_W):
		inp.z -= 1.0
	if Input.is_physical_key_pressed(KEY_S):
		inp.z += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		inp.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		inp.x += 1.0
	if inp.length_squared() > 1.0:
		inp = inp.normalized()
	var dir := inp.rotated(Vector3.UP, yaw)
	var sprint := Input.is_physical_key_pressed(KEY_SHIFT) or (touch_mode and touch_sprint)
	var target_speed := SPRINT_SPEED if sprint else WALK_SPEED
	var target := dir * target_speed
	var accel := GROUND_ACCEL if player.is_on_floor() else AIR_ACCEL
	player.velocity.x = move_toward(player.velocity.x, target.x, accel * delta)
	player.velocity.z = move_toward(player.velocity.z, target.z, accel * delta)
	if player.is_on_floor():
		if player.velocity.y < 0.0:
			player.velocity.y = 0.0
		if Input.is_physical_key_pressed(KEY_SPACE) or (touch_mode and touch_deployed and touch_jump):
			player.velocity.y = JUMP_V
	else:
		player.velocity.y -= GRAVITY * delta
		player.velocity.y = maxf(player.velocity.y, -30.0)
	player.rotation.y = yaw
	player.move_and_slide()
	# safety net: if the capsule somehow falls out of the map, respawn
	if player.position.y < -6.0:
		_respawn(team)


func _process(delta: float) -> void:
	recoil = recoil.lerp(Vector2.ZERO, clampf(delta * 9.0, 0.0, 1.0))
	if player:
		player.rotation.y = yaw
		head.rotation.x = pitch + recoil.x
		head.rotation.y = recoil.y
		if player_model:
			var wv := Vector3(player.velocity.x, 0.0, player.velocity.z)
			var local_v := player_model.global_transform.basis.inverse() * wv
			player_model.update_locomotion(wv.length(), player.is_on_floor(), player.velocity.y, local_v)
	if mode == "free":
		var inp := Vector3.ZERO
		if touch_mode and touch_joy_active:
			inp.x += touch_joystick.x
			inp.z += touch_joystick.y
		if Input.is_physical_key_pressed(KEY_W):
			inp.z -= 1.0
		if Input.is_physical_key_pressed(KEY_S):
			inp.z += 1.0
		if Input.is_physical_key_pressed(KEY_A):
			inp.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			inp.x += 1.0
		var dy := 0.0
		if Input.is_physical_key_pressed(KEY_SPACE) or (touch_mode and touch_jump):
			dy += 1.0
		if Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_C):
			dy -= 1.0
		var spd := 16.0 if (Input.is_physical_key_pressed(KEY_SHIFT) or (touch_mode and touch_sprint)) else 6.5
		var move_local := Vector3(inp.x, 0.0, inp.z)
		if move_local.length_squared() > 1.0:
			move_local = move_local.normalized()
		var horiz := move_local.rotated(Vector3.UP, free_yaw) * spd
		var want := horiz + Vector3.UP * dy * spd
		_free_vel = _free_vel.lerp(want, clampf(delta * 10.0, 0.0, 1.0))
		free_pos += _free_vel * delta
		free_pos.y = clampf(free_pos.y, 0.25, 60.0)
		free_cam.global_transform = Transform3D(Basis.from_euler(Vector3(free_pitch, free_yaw, 0.0)), free_pos)
	_update_hud()


func _update_hud() -> void:
	if hud == null:
		return
	var cam_yaw := free_yaw if mode == "free" else yaw
	hud.state = {
		"team": team,
		"side": "SOUTH" if team == "ALPHA" else "NORTH",
		"mode": mode,
		"captured": _is_captured(),
		"yaw": cam_yaw,
		"pos": player.position,
		"grounded": player.is_on_floor(),
		"speed": Vector2(player.velocity.x, player.velocity.z).length(),
		"fps": int(roundf(Engine.get_frames_per_second())),
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)),
		"tris": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)),
		"hud_hidden": bool(hud.state.get("hud_hidden", false)),
		"touch": touch_mode,
		"joy": touch_joystick,
		"joy_active": touch_joy_active,
		"sprint": touch_sprint,
		"jump": touch_jump,
	}
