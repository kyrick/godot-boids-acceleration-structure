extends CanvasLayer
## Side panel with the flocking controls. Built in code so every row comes from
## one table (SECTIONS) and shares one look.
##
## Settings reach the flock through the "boids" group (set_<parameter>()).
## Everything else goes through `sim` (the RandomSpawn level), which sets it.

const ACCENT := Color("5ee6a8")
const ACCENT_HOVER := Color("8ff5c6")
const PANEL_BG := Color(0.035, 0.045, 0.06, 0.88)
const PANEL_BORDER := Color(1, 1, 1, 0.09)
const FIELD_BG := Color(1, 1, 1, 0.07)
const TRACK_BG := Color(1, 1, 1, 0.12)
const TEXT := Color(0.91, 0.94, 0.96)
const TEXT_DIM := Color(0.56, 0.62, 0.68)

const PANEL_WIDTH := 330.0
const MARGIN := 16.0

# parameter, label, min, max, step, initial, tooltip
const SECTIONS := [
	["Flocking", [
		["cohesion", "Cohesion", 0.0, 10.0, 0.1, 2.0, "Steer toward the centre of nearby boids"],
		["alignment", "Alignment", 0.0, 10.0, 0.1, 3.0, "Match the heading of nearby boids"],
		["separation", "Separation", 0.0, 10.0, 0.1, 3.0, "Steer away from boids that are too close"],
	]],
	["Movement", [
		["min_speed", "Min speed", 0.0, 500.0, 1.0, 90.0, "Boids slower than this are sped up"],
		["max_speed", "Max speed", 0.0, 500.0, 1.0, 100.0, "Top speed in pixels per second"],
		["smoothing", "Smoothness", 0.0, 0.98, 0.01, 0.92, "Steering inertia: higher turns ease in and out instead of snapping"],
		["target_force", "Flag attraction", 0.0, 10.0, 0.1, 2.0, "How strongly boids are pulled toward placed flags"],
	]],
	["Perception", [
		["view_distance", "View distance", 5.0, 200.0, 1.0, 80.0, "How far a boid can see, in pixels"],
		["avoid_distance", "Personal space", 1.0, 100.0, 1.0, 15.0, "Boids closer than this push apart (also how far from the screen edge they turn back)"],
		["max_flock_size", "Max neighbours", 1.0, 300.0, 1.0, 25.0, "A boid only reacts to this many neighbours (the closest ones)"],
	]],
]

const MIN_BOIDS := 100
## The GDScript simulation tops out around 20k boids; the native one (native/) goes far past that.
var MAX_BOIDS := 300000 if ClassDB.class_exists(&"BoidSim") else 20000

## The level this panel controls (set by RandomSpawn).
var sim: Node

var _rows := {}  # parameter -> {slider, field, step, initial}
var _count_slider: HSlider
var _count_field: LineEdit
var _look: OptionButton
var _grid_check: CheckButton
var _glow_check: CheckButton
var _random_check: CheckButton
var _stats: Label
var _stat_time := 0.0
var _stat_frames := 0
var _dot_small: ImageTexture
var _dot_big: ImageTexture


func _ready() -> void:
	_dot_small = _make_dot(8, ACCENT)
	_dot_big = _make_dot(10, ACCENT_HOVER)
	_build()


func _build() -> void:
	# a full-screen frame leaves a margin around the panel, which hugs the left edge
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE  # clicks outside the panel reach the level
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var frame := MarginContainer.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		frame.add_theme_constant_override("margin_" + side, int(MARGIN))
	root.add_child(frame)
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := PanelContainer.new()
	panel.theme = _make_theme()
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	frame.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	panel.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	scroll.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	margin.add_child(box)

	# header
	var title := Label.new()
	title.text = "Boids"
	title.add_theme_font_size_override("font_size", 26)
	box.add_child(title)
	_stats = Label.new()
	_stats.add_theme_color_override("font_color", TEXT_DIM)
	_stats.add_theme_font_size_override("font_size", 13)
	box.add_child(_stats)

	# population and look
	_section(box, "Simulation")
	_build_count_row(box)
	_build_look_row(box)
	_grid_check = _toggle(box, "Show grid", "G", func(on): sim.set_grid_visible(on))
	_glow_check = _toggle(box, "Show view radius / glow", "V", func(on): _flock().set_glow(on))
	_random_check = _toggle(box, "Random neighbour sampling", "", func(on): _flock().set_random_sampling(on))
	_random_check.tooltip_text = "When more boids are in view than Max neighbours, look at a varied sample instead of always the same nearest ones."

	for section in SECTIONS:
		_section(box, section[0])
		for def in section[1]:
			_build_row(box, def)

	# actions
	box.add_child(_spacer(8))
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	box.add_child(buttons)
	buttons.add_child(_button("Respawn  (R)", func(): sim.reset_boids()))
	buttons.add_child(_button("Reset all  (Q)", func(): sim.reset_simulation()))

	var hints := Label.new()
	hints.text = "Click: place flag    Right-click: clear flags\nSpace: hide panel    Esc: quit"
	hints.add_theme_color_override("font_color", TEXT_DIM)
	hints.add_theme_font_size_override("font_size", 12)
	box.add_child(_spacer(2))
	box.add_child(hints)


func _section(parent: Container, text: String) -> void:
	parent.add_child(_spacer(8))
	var label := Label.new()
	label.text = text.to_upper()
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", ACCENT)
	parent.add_child(label)
	var line := HSeparator.new()
	parent.add_child(line)


func _spacer(height: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, height)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


# ---- parameter rows ---------------------------------------------------------

func _build_row(parent: Container, def: Array) -> void:
	var parameter: String = def[0]
	var step: float = def[4]
	var slider := _make_slider(def[2], def[3], step, def[5])
	var field := _make_field()
	_label_row(parent, def[1], def[6], field)
	parent.add_child(slider)
	_rows[parameter] = {"slider": slider, "field": field, "step": step, "initial": def[5]}

	slider.value_changed.connect(func(value: float):
		field.text = _format(value, step)
		get_tree().call_group("boids", "set_" + parameter, value))
	_wire_field(field, slider)
	field.text = _format(slider.value, step)


func _build_count_row(parent: Container) -> void:
	_count_slider = _make_slider(MIN_BOIDS, MAX_BOIDS, 100.0, 1000.0)
	_count_slider.exp_edit = true  # logarithmic, so 1,000 and 100,000 are both easy to hit
	_count_field = _make_field()
	_label_row(parent, "Boids", "How many boids to simulate", _count_field)
	parent.add_child(_count_slider)
	_count_slider.value_changed.connect(func(value: float): _count_field.text = str(int(value)))
	# respawning on every tick of a drag would be chaotic, so apply on release
	_count_slider.drag_ended.connect(func(changed: bool):
		if changed:
			sim.set_boid_count(int(_count_slider.value)))
	_count_field.text_submitted.connect(func(text: String):
		var n := clampi(int(text.to_float()), MIN_BOIDS, MAX_BOIDS)
		_count_slider.set_value_no_signal(n)
		_count_field.text = str(n)
		_count_field.release_focus()
		sim.set_boid_count(n))
	_count_field.focus_exited.connect(func(): _count_field.text = str(int(_count_slider.value)))


func _build_look_row(parent: Container) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Look"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	_look = OptionButton.new()
	_look.add_item("Crow")
	_look.add_item("Neon")
	_look.add_item("Water")
	_look.add_item("Droplets")
	_look.add_item("Fluid")
	_look.focus_mode = Control.FOCUS_NONE
	_look.custom_minimum_size = Vector2(130, 0)
	_look.item_selected.connect(func(index: int): _flock().set_style(index))
	row.add_child(_look)
	parent.add_child(row)


func _label_row(parent: Container, text: String, tooltip: String, field: LineEdit) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = text
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(field)
	parent.add_child(row)


func _make_slider(min_value: float, max_value: float, step: float, value: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.set_value_no_signal(value)
	slider.focus_mode = Control.FOCUS_NONE  # keep Space etc. for the shortcuts
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(0, 16)
	return slider


func _make_field() -> LineEdit:
	var field := LineEdit.new()
	field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	field.custom_minimum_size = Vector2(72, 0)
	field.select_all_on_focus = true
	return field


# Typing a number into a value box moves its slider (which applies it).
func _wire_field(field: LineEdit, slider: HSlider) -> void:
	field.text_submitted.connect(func(text: String):
		if text.is_valid_float():
			slider.value = clampf(text.to_float(), slider.min_value, slider.max_value)
		field.text = _format(slider.value, slider.step)
		field.release_focus())
	field.focus_exited.connect(func(): field.text = _format(slider.value, slider.step))


func _format(value: float, step: float) -> String:
	return "%d" % value if step >= 1.0 else "%.1f" % value


func _toggle(parent: Container, text: String, key: String, on_toggled: Callable) -> CheckButton:
	var check := CheckButton.new()
	check.text = text if key.is_empty() else "%s   (%s)" % [text, key]
	check.focus_mode = Control.FOCUS_NONE
	check.toggled.connect(on_toggled)
	parent.add_child(check)
	return check


func _button(text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(on_pressed)
	return button


# ---- the API RandomSpawn uses ----------------------------------------------

func get_current_values() -> Dictionary:
	var values := {}
	for parameter in _rows:
		values[parameter] = _rows[parameter].slider.value
	return values


## Put every control back to its default.
func reset() -> void:
	for parameter in _rows:
		_rows[parameter].slider.value = _rows[parameter].initial


# ---- live state --------------------------------------------------------------

func _flock() -> Node:
	return get_tree().get_first_node_in_group("boids")


func _process(delta: float) -> void:
	if sim == null or not visible:
		return
	var flock := _flock()

	# keep the controls in step with changes made by keyboard shortcuts or Reset all
	_grid_check.set_pressed_no_signal(sim.is_grid_visible())
	_glow_check.set_pressed_no_signal(flock.is_glow_on())
	_random_check.set_pressed_no_signal(flock.random_sampling)
	_look.select(flock.style)
	if not _count_field.has_focus() and not _count_slider.has_focus():
		_count_slider.set_value_no_signal(sim.starting_boids)
		_count_field.text = str(sim.starting_boids)

	# frame time averaged over half a second
	_stat_time += delta
	_stat_frames += 1
	if _stat_time >= 0.5:
		_stats.text = "%d boids   %.1f ms   %d fps" % [flock.count, 1000.0 * _stat_time / _stat_frames, roundi(_stat_frames / _stat_time)]
		_stat_time = 0.0
		_stat_frames = 0


# A click anywhere else takes the keyboard back from a value box, so the
# shortcut keys (Space, G, V, R, Q) work again.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var focused := get_viewport().gui_get_focus_owner()
		if focused is LineEdit and not focused.get_global_rect().has_point(event.position):
			focused.release_focus()


# ---- look --------------------------------------------------------------------

func _flat(color: Color, radius := 6, border := Color.TRANSPARENT, border_width := 0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(radius)
	box.border_color = border
	box.set_border_width_all(border_width)
	return box


func _make_dot(radius: int, color: Color) -> ImageTexture:
	var size := radius * 2 + 2
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size, size) / 2.0
	for x in size:
		for y in size:
			var edge := clampf(radius - Vector2(x + 0.5, y + 0.5).distance_to(center) + 0.5, 0.0, 1.0)
			image.set_pixel(x, y, Color(color.r, color.g, color.b, edge))
	return ImageTexture.create_from_image(image)


func _make_theme() -> Theme:
	var theme := Theme.new()
	var panel := _flat(PANEL_BG, 14, PANEL_BORDER, 1)
	theme.set_stylebox("panel", "PanelContainer", panel)

	theme.set_font_size("font_size", "Label", 15)
	theme.set_color("font_color", "Label", TEXT)

	# slider: thin track, accent fill, round handle that grows on hover
	var track := _flat(TRACK_BG, 3)
	track.content_margin_top = 2
	track.content_margin_bottom = 2
	var fill := _flat(ACCENT, 3)
	fill.content_margin_top = 2
	fill.content_margin_bottom = 2
	theme.set_stylebox("slider", "HSlider", track)
	theme.set_stylebox("grabber_area", "HSlider", fill)
	theme.set_stylebox("grabber_area_highlight", "HSlider", fill)
	theme.set_icon("grabber", "HSlider", _dot_small)
	theme.set_icon("grabber_highlight", "HSlider", _dot_big)
	theme.set_icon("grabber_disabled", "HSlider", _dot_small)

	# value boxes
	var field := _flat(FIELD_BG, 6)
	field.content_margin_left = 8
	field.content_margin_right = 8
	field.content_margin_top = 3
	field.content_margin_bottom = 3
	var field_focus := _flat(FIELD_BG.lightened(0.1), 6, ACCENT, 1)
	field_focus.content_margin_left = 8
	field_focus.content_margin_right = 8
	field_focus.content_margin_top = 3
	field_focus.content_margin_bottom = 3
	theme.set_stylebox("normal", "LineEdit", field)
	theme.set_stylebox("focus", "LineEdit", field_focus)
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(ACCENT, 0.35))
	theme.set_font_size("font_size", "LineEdit", 14)

	# buttons
	for state in ["normal", "hover", "pressed", "focus"]:
		var color := FIELD_BG
		if state == "hover":
			color = FIELD_BG.lightened(0.18)
		elif state == "pressed":
			color = Color(ACCENT, 0.3)
		var button := _flat(color, 8)
		button.content_margin_top = 8
		button.content_margin_bottom = 8
		theme.set_stylebox(state, "Button", button)
		theme.set_stylebox(state, "OptionButton", button)
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", ACCENT_HOVER)
	theme.set_color("font_color", "OptionButton", TEXT)
	theme.set_color("font_hover_color", "OptionButton", Color.WHITE)
	theme.set_font_size("font_size", "Button", 14)
	theme.set_font_size("font_size", "OptionButton", 14)

	# toggles: no background, just the switch
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		var flat := StyleBoxEmpty.new()
		flat.content_margin_top = 2
		flat.content_margin_bottom = 2
		theme.set_stylebox(state, "CheckButton", flat)
	theme.set_color("font_color", "CheckButton", TEXT)
	theme.set_color("font_hover_color", "CheckButton", Color.WHITE)
	theme.set_color("font_pressed_color", "CheckButton", TEXT)
	theme.set_color("font_hover_pressed_color", "CheckButton", Color.WHITE)
	theme.set_font_size("font_size", "CheckButton", 14)

	var line := StyleBoxLine.new()
	line.color = Color(1, 1, 1, 0.08)
	line.thickness = 1
	theme.set_stylebox("separator", "HSeparator", line)
	theme.set_constant("separation", "HSeparator", 4)

	# tooltips
	var tip := _flat(Color(0.1, 0.12, 0.15, 0.98), 6, PANEL_BORDER, 1)
	tip.content_margin_left = 10
	tip.content_margin_right = 10
	tip.content_margin_top = 6
	tip.content_margin_bottom = 6
	theme.set_stylebox("panel", "TooltipPanel", tip)
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font_size("font_size", "TooltipLabel", 13)
	return theme
