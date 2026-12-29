extends Control
## Custom-drawn HUD for DOCKSIDE 07. One Control, zero child nodes,
## everything painted in _draw() with a handful of fonts.

const WA = preload("res://scripts/weapon_assets.gd")
const BG := Color(0.047, 0.075, 0.114, 0.86)
const BORDER := Color(0.36, 0.48, 0.60, 0.35)
const CREAM := Color("#f3e8d3")
const MUTED := Color("#93a6ba")
const ORANGE := Color("#ff7f35")
const TEAL := Color("#2fd6d0")
const YELLOW := Color("#f6bb2e")
const NAVY := Color("#0c1622")
const DIM := Color(0.80, 0.86, 0.92, 0.72)

var state := {
	"team": "ALPHA", "side": "SOUTH", "mode": "fp", "captured": false,
	"yaw": 0.0, "pos": Vector3.ZERO, "grounded": true, "speed": 0.0,
	"fps": 0, "draw_calls": 0, "tris": 0, "hud_hidden": false, "hint": "",
	"touch": false, "joy": Vector2.ZERO, "joy_active": false, "sprint": false, "jump": false,
}
var _fb: Font
var _fs: Font
var _rs: Font
var _rm: Font
var _smooth_fps := 60.0
var editing := false
var offs := {}
var sizes := {}
var selected := ""
var lite := false  # perf test: draw only the FPS number


func _ready() -> void:
	_fb = load("res://assets/fonts/BarlowCondensed-Bold.ttf")
	_fs = load("res://assets/fonts/BarlowCondensed-SemiBold.ttf")
	_rs = load("res://assets/fonts/Rajdhani-SemiBold.ttf")
	_rm = load("res://assets/fonts/Rajdhani-Medium.ttf")
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	_smooth_fps = lerpf(_smooth_fps, float(state.fps), clampf(delta * 6.0, 0.0, 1.0))
	if not state.hud_hidden:
		queue_redraw()


func _team_col() -> Color:
	return ORANGE if state.team == "ALPHA" else TEAL


## Screen-space layout for touch controls, shared with scripts/main.gd for hit-testing.
## Logical HUD coordinates (1280x720 reference, expanded to the device aspect).
func touch_layout() -> Dictionary:
	var lay := _base_layout()
	for k in offs:
		if k == "joy":
			lay.joy_center += offs[k]
		elif lay.has(k):
			lay[k].c += offs[k]
	if offs.has("joy"):
		lay.joy_zone = Rect2(lay.joy_center - Vector2(250, 250), Vector2(500, 500))
	for k in sizes:
		if k == "joy":
			lay.joy_radius *= sizes[k]
			lay.knob_radius *= sizes[k]
		elif lay.has(k):
			lay[k].r *= sizes[k]
	return lay


func _base_layout() -> Dictionary:
	var W := size.x
	var H := size.y
	return {
		"joy_center": Vector2(152.0, H - 146.0),
		"joy_radius": 98.0,
		"knob_radius": 42.0,
		"joy_zone": Rect2(16.0, H * 0.30, W * 0.44, H * 0.70 - 16.0),
		"fire": {"c": Vector2(W - 120.0, H - 270.0), "r": 58.0, "label": "FIRE"},
		"reload": {"c": Vector2(W - 384.0, H - 200.0), "r": 34.0, "label": "LOAD"},
		"scope": {"c": Vector2(W - 250.0, H - 330.0), "r": 40.0, "label": "SCOPE"},
		"swap": {"c": Vector2(W - 120.0, H - 390.0), "r": 34.0, "label": "SWAP"},
		"jump": {"c": Vector2(W - 102.0, H - 108.0), "r": 62.0, "label": "JUMP"},
		"sprint": {"c": Vector2(W - 242.0, H - 86.0), "r": 44.0, "label": "SPRINT"},
		"view": {"c": Vector2(W - 246.0, H - 220.0), "r": 44.0, "label": "VIEW"},
		"respawn": {"c": Vector2(W - 384.0, H - 86.0), "r": 34.0, "label": "RESET"},
	}


func _panel(x: float, y: float, w: float, h: float, accent: Color, cut := 10.0) -> void:
	# clipped-corner panel: main body + accent spine + corner notch
	var pts := PackedVector2Array([
		Vector2(x + cut, y), Vector2(x + w, y), Vector2(x + w, y + h - cut),
		Vector2(x + w - cut, y + h), Vector2(x, y + h), Vector2(x, y + cut)])
	draw_colored_polygon(pts, BG)
	draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4], pts[5], pts[0]]), BORDER, 1.0, true)
	draw_colored_polygon(PackedVector2Array([
		Vector2(x, y + cut), Vector2(x + 4, y + cut - 2), Vector2(x + 4, y + h), Vector2(x, y + h)]), accent)
	draw_line(Vector2(x + w - 42, y), Vector2(x + w, y), accent, 2.0)


func _txt(pos: Vector2, text: String, fnt: Font, fsize: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	draw_string(fnt, pos, text, align, width, fsize, col)


func _draw() -> void:
	if state.hud_hidden:
		return
	var cb = get_tree().current_scene.combat
	if not editing and cb and cb.weapon == 2 and float(cb.scope_alpha) > 0.004:
		_draw_scope(cb, float(cb.scope_alpha))
		return
	if editing:
		_draw_touch(_team_col(), false)
		_extra_buttons()
		_txt(Vector2(0, 90), "DRAG TO MOVE  ·  SELECTED: " + selected.to_upper(), _fb, 36, CREAM, HORIZONTAL_ALIGNMENT_CENTER, size.x)
		return
	if lite:
		_txt(Vector2(size.x - 150.0, 70.0), "%d FPS" % roundi(_smooth_fps), _fb, 44, CREAM)
		if state.touch:
			_draw_touch(_team_col(), state.mode == "free")
		_reticle(size.x * 0.5, size.y * 0.5, _team_col())
		_combat_hud()
		return
	_combat_hud()
	var W := size.x
	var H := size.y
	var tc := _team_col()
	var mode: String = state.mode
	var free_mode: bool = mode == "free"
	var touch: bool = bool(state.get("touch", false))

	# ---------------- top-left: brand + team ----------------
	_panel(26, 22, 388, 102, tc)
	_txt(Vector2(48, 62), "DOCKSIDE // 07", _fb, 38, CREAM)
	_txt(Vector2(49, 81), "1V1 DUEL ARENA   ·   BLOCK 07   ·   DOCKSIDE FOUNDRY", _rs, 13, MUTED)
	# team chip
	var chip := "PLAYER // %s  ·  %s SPAWN" % [state.team, state.side]
	var cw := _rs.get_string_size(chip, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 26.0
	draw_rect(Rect2(48, 92, cw, 22), Color(tc.r, tc.g, tc.b, 0.22))
	draw_rect(Rect2(48, 92, cw, 22), Color(tc.r, tc.g, tc.b, 0.85), false, 1.0)
	draw_circle(Vector2(60, 103), 4.0, tc)
	_txt(Vector2(70, 107.5), chip, _rs, 14, CREAM)

	# ---------------- top-right: perf badge ----------------
	var pw := 252.0
	var px := W - 26.0 - pw
	_panel(px, 22, pw, 102, YELLOW)
	_txt(Vector2(px + 18, 50), "PERF", _rs, 13, MUTED)
	_txt(Vector2(px + 18, 96), "%d" % roundi(_smooth_fps), _fb, 44, CREAM)
	_txt(Vector2(px + 96, 96), "FPS", _rs, 16, MUTED)
	draw_line(Vector2(px + 144, 34), Vector2(px + 144, 108), BORDER, 1.0)
	_txt(Vector2(px + 158, 50), "DRAW CALLS", _rs, 12, MUTED)
	_txt(Vector2(px + 158, 76), "%d" % int(state.draw_calls), _fb, 26, CREAM)
	_txt(Vector2(px + 158, 100), "%s TRIS" % _fmt_k(int(state.tris)), _rs, 13, MUTED)

	# ---------------- top-centre: compass ----------------
	var cw2 := 330.0
	var cx0 := (W - cw2) * 0.5
	_panel(cx0, 22, cw2, 42, tc, 8.0)
	var bearing := fposmod(-rad_to_deg(float(state.yaw)), 360.0)
	var cxm := W * 0.5
	for d in range(-90, 91, 15):
		var ang := (roundf(bearing / 15.0) * 15.0) + d
		var diff := wrapf(ang - bearing, -180.0, 180.0)
		if absf(diff) > 92.0:
			continue
		var tx := cxm + diff * 1.55
		var a := ang - floorf(ang / 360.0) * 360.0
		var label := ""
		var major := false
		if int(roundf(a)) % 90 == 0:
			label = ["N", "E", "S", "W"][int(roundf(a / 90.0)) % 4]
			major = true
		elif int(roundf(a)) % 45 == 0:
			label = str(int(roundf(a)))
		var fade := clampf(1.0 - absf(diff) / 92.0, 0.0, 1.0)
		if label != "" and major:
			_txt(Vector2(tx - 14, 48), label, _fb, 17, YELLOW.lerp(MUTED, 1.0 - fade), HORIZONTAL_ALIGNMENT_CENTER, 28)
		elif label != "":
			_txt(Vector2(tx - 14, 46), label, _rs, 12, Color(0.75, 0.82, 0.9, fade * 0.8), HORIZONTAL_ALIGNMENT_CENTER, 28)
		else:
			draw_line(Vector2(tx, 50), Vector2(tx, 57), Color(0.75, 0.82, 0.9, fade * 0.65), 1.0)
	draw_colored_polygon(PackedVector2Array([Vector2(cxm - 5, 24), Vector2(cxm + 5, 24), Vector2(cxm, 32)]), tc)

	# mode badge under compass
	var mode_label := "FIRST PERSON // OPERATOR VIEW"
	if mode == "tp":
		mode_label = "THIRD PERSON // OPERATOR VIEW" if not touch else "THIRD PERSON // TAP VIEW TO SWITCH"
	elif mode == "free":
		mode_label = "FREE-CAM INSPECTION // TAB TO RETURN" if not touch else "FREE-CAM // TAP VIEW TO RETURN"
	else:
		mode_label = "FIRST PERSON // OPERATOR VIEW" if not touch else "MOBILE // OPERATOR VIEW"
	var mlw := _rs.get_string_size(mode_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 28.0
	draw_rect(Rect2(cxm - mlw * 0.5, 70, mlw, 24), Color(0.047, 0.075, 0.114, 0.72))
	draw_rect(Rect2(cxm - mlw * 0.5, 70, mlw, 24), Color(tc.r, tc.g, tc.b, 0.5), false, 1.0)
	_txt(Vector2(cxm - mlw * 0.5, 86), mode_label, _rs, 13, YELLOW if free_mode else CREAM, HORIZONTAL_ALIGNMENT_CENTER, mlw)

	# ---------------- bottom-left: key hints (desktop only) ----------------
	if not touch:
		var hints := [
			["WASD", "MOVE"], ["SHIFT", "SPRINT"], ["SPACE", "JUMP"],
			["LMB", "FIRE"], ["RMB", "AIM / SCOPE"], ["G", "RELOAD"],
			["1-3 / Q", "WEAPONS"], ["V", "VIEW"], ["TAB", "FREE-CAM"]]
		var hpw := 384.0
		var hph := 100.0
		var hpx := 22.0
		var hy := H - 28.0 - hph
		_panel(hpx, hy, hpw, hph, tc)
		var xcur := hpx + 20.0
		var row := 0
		for item in hints:
			var kw := _measure_chip(item[0])
			var dw := _rs.get_string_size(item[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
			if xcur + kw + 6.0 + dw + 12.0 > hpx + hpw - 10.0:
				row += 1
				xcur = hpx + 20.0
			if row > 2:
				break
			var ky := hy + 16.0 + row * 27.0
			_chip(Vector2(xcur, ky), item[0], kw, tc if item[0] in ["V", "TAB", "1-3 / Q"] else YELLOW)
			_txt(Vector2(xcur + kw + 6.0, ky + 15.5), item[1], _rs, 12, CREAM)
			xcur += kw + 6.0 + dw + 12.0

		# ---------------- bottom-right: operator telemetry ----------------
		var bw := 384.0
		var bx := W - 22.0 - bw
		var by := H - 28.0 - 80.0
		_panel(bx, by, bw, 80, tc)
		var p: Vector3 = state.pos
		_txt(Vector2(bx + 18, by + 25), "OPERATOR // %s" % state.team, _fb, 20, CREAM)
		var st_col := TEAL if bool(state.grounded) else YELLOW
		_txt(Vector2(bx + bw - 112, by + 24), "GROUNDED" if state.grounded else "AIRBORNE", _rs, 13, st_col, HORIZONTAL_ALIGNMENT_RIGHT, 96)
		draw_line(Vector2(bx + 16, by + 34), Vector2(bx + bw - 10, by + 34), BORDER, 1.0)
		_txt(Vector2(bx + 18, by + 54), "POS  %+.1f  %+.1f  %+.1f" % [p.x, p.y, p.z], _rm, 15, DIM)
		_txt(Vector2(bx + 18, by + 72), "SPEED  %.1f m/s" % float(state.speed), _rm, 15, DIM)
		_txt(Vector2(bx + bw - 128, by + 72), "R=%.2f  H=1.80" % 0.38, _rm, 14, MUTED, HORIZONTAL_ALIGNMENT_RIGHT, 112)

	# ---------------- touch controls (mobile) ----------------
	if touch:
		_draw_touch(tc, free_mode)

	# ---------------- reticle ----------------
	var scoped_sniper: bool = cb != null and cb.scoped and cb.weapon == 2
	if mode != "free" and not scoped_sniper:
		_reticle(cxm, H * 0.5, tc)
	elif mode == "free":
		# free-cam crosshair
		draw_line(Vector2(cxm - 14, H * 0.5), Vector2(cxm + 14, H * 0.5), Color(1, 1, 1, 0.6), 1.5)
		draw_line(Vector2(cxm, H * 0.5 - 14), Vector2(cxm, H * 0.5 + 14), Color(1, 1, 1, 0.6), 1.5)
		draw_circle(Vector2(cxm, H * 0.5), 3.0, ORANGE)

	# ---------------- click-to-deploy overlay ----------------
	if not bool(state.captured):
		draw_rect(Rect2(0, 0, W, H), Color(0.015, 0.03, 0.055, 0.62))
		var cw3 := 640.0
		var ch3 := 248.0
		var ox := (W - cw3) * 0.5
		var oy := (H - ch3) * 0.5
		_panel(ox, oy, cw3, ch3, tc, 16.0)
		_txt(Vector2(ox, oy + 44), "DOCKSIDE 07  //  1V1 ARENA", _rs, 15, tc, HORIZONTAL_ALIGNMENT_CENTER, cw3)
		_txt(Vector2(ox, oy + 104), "TAP TO DEPLOY" if touch else "CLICK TO DEPLOY", _fb, 56, CREAM, HORIZONTAL_ALIGNMENT_CENTER, cw3)
		draw_line(Vector2(ox + 70, oy + 122), Vector2(ox + cw3 - 70, oy + 122), Color(tc.r, tc.g, tc.b, 0.8), 2.0)
		if touch:
			_txt(Vector2(ox, oy + 154), "LEFT THUMB move   ·   RIGHT THUMB look", _rs, 17, CREAM, HORIZONTAL_ALIGNMENT_CENTER, cw3)
			_txt(Vector2(ox, oy + 184), "JUMP hold to hop   ·   SPRINT toggle   ·   VIEW camera   ·   RESET", _rm, 16, MUTED, HORIZONTAL_ALIGNMENT_CENTER, cw3)
		else:
			_txt(Vector2(ox, oy + 154), "MOUSE LOOK   ·   WASD MOVE   ·   SHIFT SPRINT   ·   SPACE JUMP", _rs, 17, CREAM, HORIZONTAL_ALIGNMENT_CENTER, cw3)
			_txt(Vector2(ox, oy + 184), "1-3 / Q weapons   ·   V third-person view   ·   TAB free-cam   ·   T swap side", _rm, 16, MUTED, HORIZONTAL_ALIGNMENT_CENTER, cw3)
		draw_rect(Rect2(ox + 150, oy + 200, cw3 - 300, 30), Color(tc.r, tc.g, tc.b, 0.2))
		_txt(Vector2(ox, oy + 220), "TAP ANYWHERE TO START" if touch else "CLICK ANYWHERE TO CAPTURE THE MOUSE", _rs, 14, YELLOW, HORIZONTAL_ALIGNMENT_CENTER, cw3)


func _draw_scope(c, alpha: float = 1.0) -> void:
	var W := size.x
	var H := size.y
	var ctr := Vector2(W * 0.5, H * 0.5)
	var t := clampf(alpha, 0.0, 1.0)
	var r: float = minf(W, H) * 0.445
	# opening iris: the mask hole closes from off-screen down to the lens radius as the rifle comes up
	var hole: float = lerpf(maxf(W, H) * 0.80, r, t)
	var ra: float = smoothstep(0.30, 0.85, t)
	# --- true circular mask: quad strip from the hole to well outside the screen ---
	var seg := 72
	var big := maxf(W, H) * 2.4
	for i in seg:
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		var d0 := Vector2(cos(a0), sin(a0))
		var d1 := Vector2(cos(a1), sin(a1))
		var quad := PackedVector2Array([
			ctr + d0 * hole, ctr + d1 * hole, ctr + d1 * big, ctr + d0 * big])
		draw_colored_polygon(quad, Color.BLACK)
	if t < 0.02:
		return
	# lens edge vignette (inside shadow + soft rim)
	for i in 6:
		var rr: float = r - 2.0 - float(i) * 7.0
		draw_arc(ctr, rr, 0.0, TAU, 110, Color(0.0, 0.0, 0.0, (0.26 - float(i) * 0.036) * ra), 15.0, true)
	draw_arc(ctr, r - 1.0, 0.0, TAU, 110, Color(0.72, 0.82, 0.78, 0.14 * ra), 2.5, true)
	# scope body rim
	draw_arc(ctr, r + 7.0, 0.0, TAU, 110, Color(0.027, 0.035, 0.047, ra), 15.0, true)
	draw_arc(ctr, r + 0.5, 0.0, TAU, 110, Color(0.17, 0.19, 0.22, ra), 2.5, true)
	draw_arc(ctr, r + 13.5, 0.0, TAU, 110, Color(0.10, 0.12, 0.145, ra), 2.0, true)
	# adjustment screws on the rim
	for a in [0.0, PI * 0.5, PI, PI * 1.5]:
		var sp := ctr + Vector2(cos(a), sin(a)) * (r + 7.5)
		draw_circle(sp, 3.2, Color(0.235, 0.267, 0.306, ra))
		draw_circle(sp, 1.4, Color(0.04, 0.047, 0.06, ra))
	# subtle lens tint
	draw_circle(ctr, r - 12.0, Color(0.42, 0.62, 0.56, 0.028 * ra))
	# full crosshair with centre gap
	var gap := 11.0
	var col := Color(0.02, 0.03, 0.03, 0.92 * ra)
	draw_line(Vector2(ctr.x - r + 12.0, ctr.y), Vector2(ctr.x - gap, ctr.y), col, 2.0, true)
	draw_line(Vector2(ctr.x + gap, ctr.y), Vector2(ctr.x + r - 12.0, ctr.y), col, 2.0, true)
	draw_line(Vector2(ctr.x, ctr.y - r + 12.0), Vector2(ctr.x, ctr.y - gap), col, 2.0, true)
	draw_line(Vector2(ctr.x, ctr.y + gap), Vector2(ctr.x, ctr.y + r - 12.0), col, 2.0, true)
	# thick duplex posts near the rim
	var post := Color(0.01, 0.015, 0.015, 0.96 * ra)
	draw_line(Vector2(ctr.x - r + 10.0, ctr.y), Vector2(ctr.x - r + 86.0, ctr.y), post, 5.0, true)
	draw_line(Vector2(ctr.x + r - 10.0, ctr.y), Vector2(ctr.x + r - 86.0, ctr.y), post, 5.0, true)
	draw_line(Vector2(ctr.x, ctr.y + r - 10.0), Vector2(ctr.x, ctr.y + r - 86.0), post, 5.0, true)
	draw_line(Vector2(ctr.x, ctr.y - r + 10.0), Vector2(ctr.x, ctr.y - r + 86.0), post, 5.0, true)
	# mil-dot ladder below centre and windage ticks
	for i in range(1, 7):
		var y := ctr.y + float(i) * 27.0
		if y > ctr.y + r - 96.0:
			break
		var w := 16.0 if i % 2 == 0 else 9.0
		draw_line(Vector2(ctr.x - w, y), Vector2(ctr.x + w, y), col, 1.6, true)
		if i % 2 == 0:
			_txt(Vector2(ctr.x + 26.0, y + 5.0), str(i * 2), _rs, 12, Color(0.9, 0.95, 0.92, 0.72 * ra))
	for i in [-3, -2, -1, 1, 2, 3]:
		var x := ctr.x + float(i) * 31.0
		var hh := 14.0 if absi(i) % 2 == 0 else 8.0
		draw_line(Vector2(x, ctr.y - hh), Vector2(x, ctr.y + hh), col, 1.5, true)
	# centre dot
	draw_circle(ctr, 3.4, Color(0.0, 0.0, 0.0, 0.9 * ra))
	draw_circle(ctr, 2.0, Color(1.0, 0.353, 0.235, ra))
	# minimal scope readout (no panels covering the lens)
	var widx: int = clampi(int(c.weapon), 0, WA.WEAPONS.size() - 1)
	var wdef: Dictionary = WA.WEAPONS[widx]
	var tc := _team_col()
	var ly := ctr.y + r - 74.0
	draw_line(Vector2(ctr.x - 160.0, ly - 22.0), Vector2(ctr.x + 160.0, ly - 22.0), Color(1, 1, 1, 0.22 * ra), 1.0)
	_txt(Vector2(ctr.x - 158.0, ly), str(wdef.short), _fb, 26, Color(1, 1, 1, 0.92 * ra))
	_txt(Vector2(ctr.x - 158.0, ly + 20.0), "SCOPE  //  %.1fx ZOOM" % (float(c.base_fov) / maxf(float(c.zooms[2]) if c.zooms.size() > 2 else 18.0, 1.0)), _rs, 12, Color(0.82, 0.9, 0.88, 0.72 * ra))
	_txt(Vector2(ctr.x + 40.0, ly + 2.0), "%d / %d" % [int(c.ammo[widx]), int(c.reserve[widx])], _fb, 24, Color(1, 1, 1, 0.92 * ra), HORIZONTAL_ALIGNMENT_RIGHT, 118)
	_txt(Vector2(ctr.x + 40.0, ly + 20.0), "ROUNDS", _rs, 12, Color(0.82, 0.9, 0.88, 0.72 * ra), HORIZONTAL_ALIGNMENT_RIGHT, 118)
	# corner telemetry in the black surround
	if t > 0.9:
		var ca := clampf((t - 0.9) / 0.1, 0.0, 1.0)
		_txt(Vector2(34.0, 42.0), "DOCKSIDE // 07  ·  AWM SCOPE", _rs, 13, Color(0.75, 0.82, 0.86, 0.65 * ca))
		_txt(Vector2(0.0, H - 28.0), "YOU %d : %d BOT   ·   HP %d   ·   ENEMY %d" % [int(c.score[0]), int(c.score[1]), int(c.hp), int(c.bot_hp)], _rs, 14, Color(tc.r, tc.g, tc.b, 0.85 * ca), HORIZONTAL_ALIGNMENT_CENTER, W)


func _draw_touch(tc: Color, free_mode: bool) -> void:
	var lay := touch_layout()
	var jc: Vector2 = lay.joy_center
	var jr: float = lay.joy_radius
	var kr: float = lay.knob_radius
	var active: bool = bool(state.get("joy_active", false))
	var joy: Vector2 = state.get("joy", Vector2.ZERO)
	var ring_a := 0.78 if active else 0.48

	# --- virtual joystick (left) ---
	draw_circle(jc + Vector2(0, 4), jr + 6.0, Color(0, 0, 0, 0.22))
	draw_circle(jc, jr, Color(0.047, 0.075, 0.114, 0.42 if active else 0.28))
	draw_arc(jc, jr, 0.0, TAU, 56, Color(tc.r, tc.g, tc.b, ring_a), 2.5, true)
	draw_arc(jc, jr * 0.56, 0.0, TAU, 40, Color(1, 1, 1, 0.13), 1.5, true)
	for ang in [0.0, PI * 0.5, PI, PI * 1.5]:
		var d := Vector2(cos(ang), sin(ang))
		draw_line(jc + d * (jr - 16.0), jc + d * (jr - 4.0), Color(1, 1, 1, 0.34 if active else 0.24), 2.0, true)
	# directional ticks are drawn on the joystick rim above
	var knob := jc + joy * (jr - kr * 0.72)
	draw_circle(knob + Vector2(0, 3), kr + 3.0, Color(0, 0, 0, 0.30))
	draw_circle(knob, kr, Color(tc.r, tc.g, tc.b, 0.90))
	draw_circle(knob, kr - 7.0, Color(1, 1, 1, 0.14))
	draw_arc(knob, kr, 0.0, TAU, 40, Color(1, 1, 1, 0.62), 2.0, true)
	draw_circle(knob, 5.0, Color(1, 1, 1, 0.55))
	_txt(jc + Vector2(-70, jr + 22), "MOVE", _rs, 13, Color(CREAM.r, CREAM.g, CREAM.b, 0.62), HORIZONTAL_ALIGNMENT_CENTER, 140)

	# --- action buttons (right) ---
	_touch_btn(lay.jump, tc, bool(state.get("jump", false)), true, "UP" if free_mode else "")
	_touch_btn(lay.sprint, YELLOW, bool(state.get("sprint", false)), false, "")
	_touch_btn(lay.view, CREAM, false, false, "")
	_touch_btn(lay.respawn, ORANGE, false, false, "")

	# tiny telemetry strip above the joystick
	var p: Vector3 = state.pos
	var st := "GROUNDED" if bool(state.grounded) else "AIRBORNE"
	var st_col := TEAL if bool(state.grounded) else YELLOW
	var tx := 34.0
	var ty := size.y - 300.0
	draw_rect(Rect2(tx, ty, 250.0, 26.0), Color(0.047, 0.075, 0.114, 0.66))
	draw_rect(Rect2(tx, ty, 250.0, 26.0), Color(tc.r, tc.g, tc.b, 0.45), false, 1.0)
	_txt(Vector2(tx + 10, ty + 18), "%s  ·  %.1f m/s" % [st, float(state.speed)], _rs, 13, CREAM)
	_txt(Vector2(tx + 132, ty + 18), "%+.0f %+.0f" % [p.x, p.z], _rm, 13, st_col, HORIZONTAL_ALIGNMENT_RIGHT, 108)


func _touch_btn(b: Dictionary, col: Color, active: bool, big: bool, sub: String) -> void:
	var c: Vector2 = b.c
	var r: float = b.r
	draw_circle(c + Vector2(0, 3), r + 2.0, Color(0, 0, 0, 0.32))
	draw_circle(c, r, Color(0.047, 0.075, 0.114, 0.66))
	if active:
		draw_circle(c, r - 5.0, Color(col.r, col.g, col.b, 0.88))
	elif big:
		draw_circle(c, r - 5.0, Color(col.r * 0.42 + 0.03, col.g * 0.42 + 0.04, col.b * 0.42 + 0.06, 0.72))
	else:
		draw_circle(c, r - 5.0, Color(col.r, col.g, col.b, 0.20))
	draw_arc(c, r, 0.0, TAU, 44, Color(col.r, col.g, col.b, 0.96 if active else 0.78), 3.0 if big else 2.5, true)
	if big:
		draw_arc(c, r - 5.0, 0.0, TAU, 44, Color(1, 1, 1, 0.30 if not active else 0.45), 1.5, true)
	var lbl: String = b.label
	if lbl == "SPRINT" and active:
		lbl = "SPRINT ON"
	elif lbl == "SPRINT":
		lbl = "SPRINT"
	var fs := 17 if big else (12 if lbl.length() > 6 else 14)
	var ty := c.y + (4.0 if sub == "" else -3.0)
	_txt(Vector2(c.x - r, ty + fs * 0.36), lbl, _rs, fs, CREAM, HORIZONTAL_ALIGNMENT_CENTER, r * 2.0)
	if sub != "":
		_txt(Vector2(c.x - r, ty + 17.0), sub, _rs, 11, Color(1, 1, 1, 0.7), HORIZONTAL_ALIGNMENT_CENTER, r * 2.0)


func _reticle(cx: float, cy: float, tc: Color) -> void:
	# crisp four-tick reticle with a centre dot and subtle dark outline
	for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		var a: Vector2 = Vector2(cx, cy) + d * 5.0
		var b: Vector2 = Vector2(cx, cy) + d * 12.0
		draw_line(a + Vector2(0.8, 0.8), b + Vector2(0.8, 0.8), Color(0, 0, 0, 0.55), 3.0)
		draw_line(a, b, CREAM, 2.0)
	draw_circle(Vector2(cx, cy), 2.6, Color(0, 0, 0, 0.55))
	draw_circle(Vector2(cx, cy), 1.7, tc)


func _measure_chip(key: String) -> float:
	return _rs.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 16.0


func _chip(pos: Vector2, key: String, w: float, col: Color) -> void:
	var r := Rect2(pos.x, pos.y, w, 22)
	draw_rect(r, Color(0.06, 0.09, 0.13, 0.95))
	draw_rect(r, Color(col.r, col.g, col.b, 0.8), false, 1.0)
	draw_line(pos + Vector2(2, 22), pos + Vector2(w - 2, 22), Color(col.r, col.g, col.b, 0.9), 2.0)
	_txt(Vector2(pos.x, pos.y + 16), key, _rs, 13, CREAM, HORIZONTAL_ALIGNMENT_CENTER, w)


func _fmt_k(n: int) -> String:
	if n >= 1000:
		return "%.1fk" % (float(n) / 1000.0)
	return str(n)


func _extra_buttons() -> void:
	var lay := touch_layout()
	for k in ["fire", "reload", "scope", "swap"]:
		_touch_btn(lay[k], ORANGE if k == "fire" else CREAM, false, k == "fire", "")


func _combat_hud() -> void:
	var c: Node = get_tree().current_scene.combat
	if c == null:
		return
	var W := size.x
	var H := size.y
	var tc := _team_col()
	var widx: int = clampi(int(c.weapon), 0, WA.WEAPONS.size() - 1)
	var wname: String = WA.WEAPONS[widx].name
	var touch: bool = bool(state.get("touch", false))
	var show_panels: bool = not state.hud_hidden and not lite and not touch

	# ---------------- bottom-centre: weapon + match panel ----------------
	if show_panels:
		var pw := 440.0
		var ph := 92.0
		var px := (W - pw) * 0.5
		var py := H - 28.0 - ph
		_panel(px, py, pw, ph, tc)
		# weapon name + status
		var stat: String = "RELOADING" if c._reload > 0.0 else ("SWITCHING" if c._draw > 0.0 else str(WA.WEAPONS[widx].short))
		_txt(Vector2(px + 20, py + 25), wname, _fb, 21, CREAM)
		_txt(Vector2(px + 168, py + 24), stat, _rs, 12, YELLOW if stat in ["RELOADING", "SWITCHING"] else MUTED, HORIZONTAL_ALIGNMENT_RIGHT, 92)
		# ammo
		var ammo_s := "%d" % int(c.ammo[widx])
		var low: bool = int(c.ammo[widx]) <= maxi(1, int(WA.WEAPONS[widx].mag) / 4)
		_txt(Vector2(px + 20, py + 66), ammo_s, _fb, 42, ORANGE if low else CREAM)
		var aw := _fb.get_string_size(ammo_s, HORIZONTAL_ALIGNMENT_LEFT, -1, 42).x
		_txt(Vector2(px + 24 + aw, py + 64), "/ %d" % int(c.reserve[widx]), _rs, 19, MUTED)
		_txt(Vector2(px + 24 + aw + 54, py + 63), "ROUNDS", _rs, 11, MUTED)
		draw_line(Vector2(px + 224, py + 12), Vector2(px + 224, py + ph - 12), BORDER, 1.0)

		# weapon selector chips
		var sx := px + 236.0
		var sy := py + 12.0
		for i in WA.WEAPONS.size():
			var active: bool = i == widx
			var s := "%d %s" % [i + 1, WA.WEAPONS[i].short]
			var w2 := _rs.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
			draw_rect(Rect2(sx, sy, w2, 22), Color(0.047, 0.075, 0.114, 0.9))
			draw_rect(Rect2(sx, sy, w2, 22), ORANGE if active else BORDER, false, 1.0)
			if active:
				draw_line(Vector2(sx + 2, sy + 21), Vector2(sx + w2 - 2, sy + 21), ORANGE, 2.0)
			_txt(Vector2(sx, sy + 16), s, _rs, 12, YELLOW if active else MUTED, HORIZONTAL_ALIGNMENT_CENTER, w2)
			sx += w2 + 8.0
		# score + health
		_txt(Vector2(px + 236, py + 56), "YOU %d : %d BOT" % [int(c.score[0]), int(c.score[1])], _fb, 18, CREAM)
		var hp_col := CREAM if int(c.hp) > 30 else ORANGE
		_txt(Vector2(px + 236, py + 77), "HP %d" % int(c.hp), _rs, 14, hp_col)
		var bhp_col := CREAM if int(c.bot_hp) > 30 else ORANGE
		_txt(Vector2(px + 316, py + 77), "ENEMY %d" % int(c.bot_hp), _rs, 14, bhp_col)

	# ---------------- always-on overlay feedback ----------------
	if not lite:
		if c.hit_t > 0.0:
			_txt(Vector2(0, H * 0.5 - 24), "HIT", _fb, 28, ORANGE, HORIZONTAL_ALIGNMENT_CENTER, W)
		if c._reload > 0.0:
			_txt(Vector2(0, H * 0.5 + 58), "RELOADING", _fb, 22, YELLOW, HORIZONTAL_ALIGNMENT_CENTER, W)
	if state.touch:
		_extra_buttons()


func pick(p: Vector2) -> String:
	var lay := touch_layout()
	if p.distance_to(lay.joy_center) <= lay.joy_radius:
		return "joy"
	for k in ["fire", "reload", "scope", "swap", "jump", "sprint", "view", "respawn"]:
		if p.distance_to(lay[k].c) <= lay[k].r + 14.0:
			return k
	return ""


func move_control(k: String, by: Vector2) -> void:
	offs[k] = offs.get(k, Vector2.ZERO) + by


func save_layout() -> void:
	var cfg := ConfigFile.new()
	for k in offs:
		cfg.set_value("hud", k, offs[k])
	for k in sizes:
		cfg.set_value("size", k, sizes[k])
	cfg.save("user://hud.cfg")


func load_layout() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://hud.cfg") != OK:
		return
	if cfg.has_section("hud"):
		for k in cfg.get_section_keys("hud"):
			offs[k] = cfg.get_value("hud", k)
	if cfg.has_section("size"):
		for k in cfg.get_section_keys("size"):
			sizes[k] = cfg.get_value("size", k)


func resize_control(by: float) -> void:
	if selected != "":
		sizes[selected] = clampf(sizes.get(selected, 1.0) + by, 0.6, 1.8)
		save_layout()
