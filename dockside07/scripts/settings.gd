extends Control
## Tap-to-cycle settings menu, saved to user://settings.cfg.

const PATH := "user://settings.cfg"
# key: [label, values, names, default index]
var OPTS := {
	"scale": ["3D resolution", [0.5, 0.6, 0.7, 0.85, 1.0], ["50%", "60%", "70%", "85%", "100%"], 4],
	"shadow": ["Shadows", [0, 1024, 2048], ["Off", "Low", "High"], 2],
	"dist": ["Shadow distance", [25.0, 40.0, 58.0], ["Near", "Medium", "Far"], 2],
	"fps": ["FPS limit", [30, 45, 60, 0], ["30", "45", "60", "None"], 2],
	"fog": ["Fog", [false, true], ["Off", "On"], 1],
	"bot": ["Bot difficulty", [0, 1, 2], ["Easy", "Normal", "Hard"], 1],
	"hud": ["HUD", [false, true], ["Full", "Minimal"], 0],
	"ads_mode": ["ADS mode", ["hold", "toggle"], ["Hold", "Toggle"], 0],
	"aim": ["Aim assist", [0, 1, 2, 3], ["Off", "Mild", "Normal", "Strong"], 2],
	"aim_mode": ["Assist style", ["both", "sticky", "snap"], ["Sticky + Snap", "Sticky aim", "Snap only"], 0],
	"aim_target": ["Aim target", ["auto", "body", "head"], ["Auto", "Body", "Head"], 0],
	"aim_range": ["Assist range", [12.0, 20.0, 30.0, 45.0], ["Close", "Medium", "Far", "Long"], 1],
	"aim_ads": ["Assist only ADS", [false, true], ["Off", "On"], 0],
}
var main: Node
var idx := {}
var panel: PanelContainer
var gear: Button
var done: HBoxContainer
var pages := {}
# key: [label, min, max, step, default]
var SLIDERS := {
	"SENSITIVITY": {"look": ["Look", 0.2, 3.0, 0.05, 1.0], "ads": ["Pistol / AK sight", 0.2, 2.0, 0.05, 1.0], "snip": ["Sniper scope", 0.2, 2.0, 0.05, 1.0]},
	"FIELD OF VIEW": {"fov": ["Normal", 60.0, 110.0, 1.0, 80.0], "zoom": ["AK-47 sight", 30.0, 70.0, 1.0, 52.0], "szoom": ["Sniper scope", 8.0, 35.0, 1.0, 18.0]},
}
var values := {}


func setup(m: Node) -> void:
	main = m
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	theme = Theme.new()
	theme.default_font_size = 24
	if OS.has_feature("mobile"):
		OPTS.scale[3] = 2
		OPTS.shadow[3] = 1
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	for k in OPTS:
		idx[k] = clampi(int(cfg.get_value("s", k, OPTS[k][3])), 0, OPTS[k][1].size() - 1)

	gear = _button("SETTINGS", toggle)
	add_child(gear)
	gear.set_anchors_preset(PRESET_TOP_RIGHT)
	gear.offset_left = -278
	gear.offset_right = -26
	gear.offset_top = 134
	gear.offset_bottom = 190

	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.mouse_filter = MOUSE_FILTER_IGNORE
	panel = PanelContainer.new()
	panel.visible = false
	center.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	for k in OPTS:
		var b := _button("", Callable())
		b.text = _label(k)
		b.pressed.connect(_cycle.bind(k, b))
		box.add_child(b)
	var grid := GridContainer.new()
	grid.columns = 2
	box.add_child(grid)
	grid.add_child(_button("MOVE CONTROLS", _edit.bind(true)))
	grid.add_child(_button("CLOSE", toggle))
	# two columns keep the menu on screen
	var opts := GridContainer.new()
	opts.columns = 2
	for c in box.get_children():
		if c != grid:
			c.reparent(opts)
	box.add_child(opts)
	box.move_child(opts, 0)
	done = HBoxContainer.new()
	done.visible = false
	add_child(done)
	done.set_anchors_and_offsets_preset(PRESET_CENTER)
	done.grow_horizontal = Control.GROW_DIRECTION_BOTH
	done.add_child(_button("SMALLER", func(): main.hud.resize_control(-0.1)))
	done.add_child(_button("BIGGER", func(): main.hud.resize_control(0.1)))
	done.add_child(_button("DONE", _edit.bind(false)))
	done.add_child(_button("RESET LAYOUT", _reset_layout))
	main.hud.load_layout()
	for title in SLIDERS:
		_build_page(title, center, cfg)
		grid.add_child(_button(title, _open_page.bind(title)))
	apply()


func _button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = FOCUS_NONE
	b.custom_minimum_size = Vector2(460, 56)
	if cb.is_valid():
		b.custom_minimum_size.x = 252
		b.pressed.connect(cb)
	return b


func _label(k: String) -> String:
	return "%s:  %s" % [OPTS[k][0], OPTS[k][2][idx[k]]]


func _val(k: String) -> Variant:
	return OPTS[k][1][idx[k]]


func _cycle(k: String, b: Button) -> void:
	idx[k] = (idx[k] + 1) % OPTS[k][1].size()
	b.text = _label(k)
	apply()
	_save()


func is_open() -> bool:
	return panel.visible or pages.values().any(func(p): return p.visible)


func toggle() -> void:
	var was_open := is_open()
	for p in pages.values():
		p.visible = false
	panel.visible = not was_open
	main.release_touches()
	if panel.visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _edit(on: bool) -> void:
	panel.visible = false
	gear.visible = not on
	done.visible = on
	main.hud.editing = on
	main.release_touches()
	if on:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _reset_layout() -> void:
	main.hud.offs.clear()
	main.hud.sizes.clear()
	main.hud.save_layout()


func apply() -> void:
	if values.has("look"):
		main.look_scale = values.look
		main.ads_sens = [values.ads, values.snip]
	if values.has("fov"):
		main.cam.fov = values.fov
		if main.get("combat"):
			main.combat.base_fov = values.fov
			main.combat.zooms = [values.zoom + 12.0, values.zoom, values.szoom]
	main.ads_mode = str(_val("ads_mode"))
	if main.get("combat"):
		main.combat.scoped = false
		main.combat.level = _val("bot")
		main.combat.aim_assist_level = int(_val("aim"))
		main.combat.aim_assist_mode = str(_val("aim_mode"))
		main.combat.aim_assist_target = str(_val("aim_target"))
		main.combat.aim_assist_range = float(_val("aim_range"))
		main.combat.aim_assist_ads_only = bool(_val("aim_ads"))
	get_viewport().scaling_3d_scale = _val("scale")
	Engine.max_fps = _val("fps")
	var sun: DirectionalLight3D = main.find_child("Sun", true, false)
	sun.shadow_enabled = _val("shadow") > 0
	if _val("shadow") > 0:
		RenderingServer.directional_shadow_atlas_set_size(_val("shadow"), true)
	sun.directional_shadow_max_distance = _val("dist")
	var we: WorldEnvironment = main.find_child("WorldEnvironment", true, false)
	we.environment.fog_enabled = _val("fog")
	main.hud.lite = _val("hud")


func _build_page(title: String, parent: Control, cfg: ConfigFile) -> void:
	var page := PanelContainer.new()
	page.visible = false
	parent.add_child(page)
	pages[title] = page
	var box := VBoxContainer.new()
	page.add_child(box)
	for k in SLIDERS[title]:
		var d: Array = SLIDERS[title][k]
		values[k] = float(cfg.get_value("v", k, d[4]))
		var label := Label.new()
		label.text = "%s:  %.2f" % [d[0], values[k]]
		box.add_child(label)
		var bar := HSlider.new()
		bar.min_value = d[1]
		bar.max_value = d[2]
		bar.step = d[3]
		bar.value = values[k]
		bar.custom_minimum_size = Vector2(520, 60)
		bar.value_changed.connect(func(v: float):
			values[k] = v
			label.text = "%s:  %.2f" % [d[0], v]
			apply())
		bar.drag_ended.connect(func(_changed): _save())
		box.add_child(bar)
	box.add_child(_button("BACK", _open_page.bind("")))


func _open_page(title: String) -> void:
	panel.visible = title == ""
	for k in pages:
		pages[k].visible = k == title


func _save() -> void:
	var cfg := ConfigFile.new()
	for key in idx:
		cfg.set_value("s", key, idx[key])
	for key in values:
		cfg.set_value("v", key, values[key])
	cfg.save(PATH)
