extends SceneTree
## Bakes the first-person viewmodel AnimationLibraries:
##   assets/animations/{pistol,ak47,sniper}_anims.tres
## Each library holds 6 keyframed clips: idle, walk, sprint, fire, reload, draw.
## Tracks target the ViewModel rig nodes created by scripts/viewmodel.gd:
##   Play                              (bob / kick / tilt root)
##   Play/Ads/Mount/Gun_<id>/LeftSupport/LeftHand   (off-hand layer)
##
## Run: godot --headless --path . --script res://tools/build_viewmodel_anims.gd

const WA = preload("res://scripts/weapon_assets.gd")
const OUT_DIR := "res://assets/animations"
const BAKE_FPS := 30.0


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	for w in WA.WEAPONS:
		_current_id = w.id
		var lib := AnimationLibrary.new()
		lib.add_animation("idle", _idle(w))
		lib.add_animation("walk", _walk(w))
		lib.add_animation("sprint", _sprint(w))
		lib.add_animation("fire", _fire(w))
		lib.add_animation("reload", _reload(w))
		lib.add_animation("draw", _draw(w))
		var path := "%s/%s_anims.tres" % [OUT_DIR, w.id]
		var err := ResourceSaver.save(lib, path)
		print("baked ", path, " err=", err, " clips=", lib.get_animation_list())
	quit()


# ---------------------------------------------------------------- clips

func _idle(w: Dictionary) -> Animation:
	var wt: float = 0.8 if w.id == "pistol" else (1.25 if w.id == "sniper" else 1.0)
	var length := 2.4
	var a := _anim(length, Animation.LOOP_LINEAR)
	_bake(a, length, true, func(t: float) -> Dictionary:
		var ph := t / length * TAU
		return {
			"pos": Vector3(0.0, sin(ph) * 0.004 * wt, 0.0),
			"rot": Vector3(sin(ph + 0.6) * 0.008 * wt, 0.0, sin(ph) * 0.010 * wt),
			"lh": Vector3.ZERO, "lh_rot": Vector3.ZERO,
		}, false)
	return a


func _walk(w: Dictionary) -> Animation:
	var wt: float = 0.8 if w.id == "pistol" else (1.2 if w.id == "sniper" else 1.0)
	var length := 0.56
	var a := _anim(length, Animation.LOOP_LINEAR)
	_bake(a, length, true, func(t: float) -> Dictionary:
		var ph := t / length * TAU
		return {
			"pos": Vector3(sin(ph) * 0.008 * wt, absf(sin(ph)) * 0.012 * wt, 0.0),
			"rot": Vector3(-sin(ph * 2.0) * 0.006 * wt, sin(ph) * 0.014 * wt, sin(ph) * 0.022 * wt),
			"lh": Vector3.ZERO, "lh_rot": Vector3.ZERO,
		}, false)
	return a


func _sprint(w: Dictionary) -> Animation:
	var wt: float = 0.8 if w.id == "pistol" else (1.2 if w.id == "sniper" else 1.0)
	var length := 0.42
	var a := _anim(length, Animation.LOOP_LINEAR)
	_bake(a, length, true, func(t: float) -> Dictionary:
		var ph := t / length * TAU
		return {
			"pos": Vector3(sin(ph) * 0.013 * wt, -0.028 + absf(sin(ph)) * 0.018 * wt, 0.0),
			"rot": Vector3(-0.11 - sin(ph * 2.0) * 0.015 * wt, sin(ph) * 0.035 * wt, 0.06 + sin(ph) * 0.03 * wt),
			"lh": Vector3.ZERO, "lh_rot": Vector3.ZERO,
		}, false)
	return a


func _fire(w: Dictionary) -> Animation:
	var k: float = w.kick
	var length := 0.42 if w.scope else 0.24
	var a := _anim(length, Animation.LOOP_NONE)
	# [time, pos, rot-euler] — sharp kick back, then damped return to zero.
	var keys := [
		[0.0, Vector3(0, 0, 0), Vector3(0, 0, 0)],
		[0.030, Vector3(0, 0.004, 0.038) * k, Vector3(0.062, 0.012, -0.018) * k],
		[0.075, Vector3(0, 0.002, 0.020) * k, Vector3(0.030, 0.004, -0.006) * k],
		[0.140, Vector3(0, 0.0, 0.008) * k, Vector3(0.010, 0.0, 0.002) * k],
	]
	if w.scope:
		# bolt cycle after the shot
		keys.append([0.180, Vector3(0.004, -0.006, 0.012), Vector3(-0.005, 0.02, 0.075)])
		keys.append([0.240, Vector3(0.002, -0.010, 0.040), Vector3(0.015, -0.02, 0.110)])
		keys.append([0.300, Vector3(0.0, -0.004, 0.016), Vector3(0.005, 0.0, 0.030)])
		keys.append([0.360, Vector3(0.0, 0.0, 0.004), Vector3(0.0, 0.0, 0.005)])
	keys.append([length, Vector3(0, 0, 0), Vector3(0, 0, 0)])
	var lh_keys := [
		[0.0, Vector3.ZERO, Vector3.ZERO],
		[0.035, Vector3(0, 0.006, 0.012) * k, Vector3(-0.04, 0, 0) * k],
		[0.110, Vector3.ZERO, Vector3.ZERO],
		[length, Vector3.ZERO, Vector3.ZERO],
	]
	_bake_keys(a, length, keys, lh_keys)
	return a


func _reload(w: Dictionary) -> Animation:
	var d: float = w.reload
	var sniper: bool = w.scope
	var a := _anim(d, Animation.LOOP_NONE)
	var kp := [
		[0.00, Vector3(0, 0, 0), Vector3(0, 0, 0)],
		[0.14, Vector3(-0.022, -0.055, 0.020), Vector3(-0.26, 0.10, 0.42)],
		[0.30, Vector3(-0.030, -0.078, 0.034), Vector3(-0.38, 0.14, 0.50)],
		[0.42, Vector3(-0.026, -0.062, 0.026), Vector3(-0.30, 0.10, 0.45)],
		[0.55, Vector3(-0.016, -0.046, 0.042), Vector3(-0.18, 0.06, 0.34)],
		[0.61, Vector3(-0.012, -0.034, 0.048), Vector3(-0.14, 0.04, 0.30)],
		[0.72, Vector3(-0.004, -0.014, 0.050), Vector3(0.050, -0.05, 0.20)],
		[0.79, Vector3(0.0, -0.010, 0.022), Vector3(0.015, 0.0, 0.10)],
		[0.86, Vector3(0.0, -0.020, 0.044), Vector3(-0.14, 0.02, 0.16)],
		[0.93, Vector3(0.0, -0.008, 0.012), Vector3(-0.05, 0.0, 0.05)],
		[1.00, Vector3(0, 0, 0), Vector3(0, 0, 0)],
	]
	if sniper:
		# heavier bolt-action: drop the rifle down, work the bolt, seat it again
		kp = [
			[0.00, Vector3(0, 0, 0), Vector3(0, 0, 0)],
			[0.16, Vector3(-0.030, -0.070, 0.030), Vector3(-0.22, 0.12, 0.46)],
			[0.32, Vector3(-0.040, -0.095, 0.045), Vector3(-0.14, 0.22, 0.54)],
			[0.42, Vector3(-0.034, -0.085, 0.060), Vector3(0.08, 0.16, 0.48)],
			[0.52, Vector3(-0.030, -0.080, 0.030), Vector3(-0.10, 0.20, 0.52)],
			[0.64, Vector3(-0.022, -0.060, 0.035), Vector3(-0.16, 0.10, 0.40)],
			[0.76, Vector3(-0.012, -0.036, 0.042), Vector3(-0.08, 0.04, 0.24)],
			[0.86, Vector3(-0.004, -0.016, 0.020), Vector3(0.02, 0.0, 0.10)],
			[0.94, Vector3(0.0, -0.005, 0.006), Vector3(0.0, 0.0, 0.02)],
			[1.00, Vector3(0, 0, 0), Vector3(0, 0, 0)],
		]
	var keys := []
	for key in kp:
		keys.append([float(key[0]) * d, key[1], key[2]])
	# Off-hand reaches down for a fresh magazine, seats it, then racks the action.
	var lh_keys := [
		[0.00, Vector3.ZERO, Vector3.ZERO],
		[0.14, Vector3(0.0, -0.10, 0.05), Vector3(0.35, 0.0, 0.20)],
		[0.30, Vector3(0.02, -0.19, 0.13), Vector3(0.58, 0.10, 0.22)],
		[0.44, Vector3(0.0, -0.11, 0.07), Vector3(0.36, 0.0, 0.20)],
		[0.562, Vector3(0.0, 0.010, 0.02), Vector3(0.12, 0.0, 0.14)],
		[0.63, Vector3.ZERO, Vector3.ZERO],
		[0.70, Vector3(0.0, 0.0, 0.035), Vector3(0.0, 0.0, 0.0)],
		[0.79, Vector3.ZERO, Vector3.ZERO],
		[0.86, Vector3(0.0, 0.0, 0.028), Vector3(0.0, 0.0, 0.0)],
		[0.94, Vector3.ZERO, Vector3.ZERO],
		[1.00, Vector3.ZERO, Vector3.ZERO],
	]
	var lh := []
	for key in lh_keys:
		lh.append([float(key[0]) * d, key[1], key[2]])
	_bake_keys(a, d, keys, lh)
	return a


func _draw(w: Dictionary) -> Animation:
	var length := 0.30
	var a := _anim(length, Animation.LOOP_NONE)
	var keys := [
		[0.0, Vector3(0.045, -0.30, 0.10), Vector3(-0.78, 0.18, 0.34)],
		[0.12, Vector3(0.030, -0.16, 0.05), Vector3(-0.42, 0.10, 0.20)],
		[0.20, Vector3(0.010, -0.035, 0.01), Vector3(-0.10, 0.03, 0.06)],
		[0.25, Vector3(0.0, 0.010, -0.004), Vector3(0.02, 0.0, -0.02)],
		[length, Vector3(0, 0, 0), Vector3(0, 0, 0)],
	]
	var lh_keys := [
		[0.0, Vector3(0.0, -0.12, 0.05), Vector3(-0.35, 0.0, 0.18)],
		[0.18, Vector3(0.0, -0.02, 0.01), Vector3(-0.05, 0.0, 0.02)],
		[0.24, Vector3.ZERO, Vector3.ZERO],
		[length, Vector3.ZERO, Vector3.ZERO],
	]
	_bake_keys(a, length, keys, lh_keys)
	return a


# ---------------------------------------------------------------- baking helpers

func _anim(length: float, loop_mode: int) -> Animation:
	var a := Animation.new()
	a.length = length
	a.loop_mode = loop_mode
	a.step = 1.0 / BAKE_FPS
	return a


func _eval_keys(t: float, keys: Array) -> Array:
	if t <= keys[0][0]:
		return [keys[0][1], keys[0][2]]
	for i in range(keys.size() - 1):
		var t0: float = keys[i][0]
		var t1: float = keys[i + 1][0]
		if t <= t1:
			var u: float = clampf((t - t0) / maxf(t1 - t0, 0.0001), 0.0, 1.0)
			u = u * u * (3.0 - 2.0 * u)
			return [(keys[i][1] as Vector3).lerp(keys[i + 1][1], u), (keys[i][2] as Vector3).lerp(keys[i + 1][2], u)]
	return [keys[-1][1], keys[-1][2]]


## Bakes absolute pose keys (pos + euler rot) plus optional off-hand keys.
func _bake_keys(a: Animation, length: float, keys: Array, lh_keys: Array) -> void:
	var play_pos := _add_track(a, TYPE_POSITION, "Play")
	var play_rot := _add_track(a, TYPE_ROTATION, "Play")
	var lh_path := "Play/Ads/Mount/Gun_%s/LeftSupport/LeftHand" % _current_id
	var lh_pos := _add_track(a, TYPE_POSITION, lh_path)
	var lh_rot := _add_track(a, TYPE_ROTATION, lh_path)
	var steps := int(ceilf(length * BAKE_FPS))
	for i in steps + 1:
		var t: float = minf(float(i) / BAKE_FPS, length)
		var p := _eval_keys(t, keys)
		a.position_track_insert_key(play_pos, t, p[0])
		a.rotation_track_insert_key(play_rot, t, Quaternion.from_euler(p[1]))
		var lp := _eval_keys(t, lh_keys)
		a.position_track_insert_key(lh_pos, t, lp[0])
		a.rotation_track_insert_key(lh_rot, t, Quaternion.from_euler(lp[1]))


## Bakes a procedural pose function for looping clips.
func _bake(a: Animation, length: float, loop: bool, fn: Callable, with_lh: bool) -> void:
	var play_pos := _add_track(a, TYPE_POSITION, "Play")
	var play_rot := _add_track(a, TYPE_ROTATION, "Play")
	var lh_pos := -1
	var lh_rot := -1
	if with_lh:
		var lh_path := "Play/Ads/Mount/Gun_%s/LeftSupport/LeftHand" % _current_id
		lh_pos = _add_track(a, TYPE_POSITION, lh_path)
		lh_rot = _add_track(a, TYPE_ROTATION, lh_path)
	var steps := int(roundf(length * BAKE_FPS))
	for i in steps + 1:
		var t: float = length if (loop and i == steps) else float(i) / BAKE_FPS
		var d: Dictionary = fn.call(t)
		a.position_track_insert_key(play_pos, t, d.pos)
		a.rotation_track_insert_key(play_rot, t, Quaternion.from_euler(d.rot))
		if with_lh:
			a.position_track_insert_key(lh_pos, t, d.lh)
			a.rotation_track_insert_key(lh_rot, t, Quaternion.from_euler(d.lh_rot))


const TYPE_POSITION := 1
const TYPE_ROTATION := 2

func _add_track(a: Animation, kind: int, path: String) -> int:
	var t := a.add_track(kind)
	a.track_set_path(t, NodePath(path))
	a.track_set_interpolation_type(t, Animation.INTERPOLATION_LINEAR)
	return t


var _current_id := ""
