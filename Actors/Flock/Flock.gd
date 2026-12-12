extends Node2D
## The flock. The simulation and the per-boid drawing data live in the compiled BoidSim
## extension (native/, built with scons, see native/README.md); this node owns what is
## drawn with them: the MultiMesh layers, the bloom, and the water and liquid surfaces.
## (The original pure-GDScript simulation is archived in legacy/.)
##
## The sliders drive it through the "boids" group (set_cohesion(), ...).

enum Style { CROW, NEON, WATER, DROPLETS, FLUID }

const ARROW: Texture2D = preload("res://Actors/Crow/sprites/arrow3.png")
const CROW_CIRCLE: Texture2D = preload("res://Actors/Crow/sprites/circle.png")

const CROW_GLOW_COLOR := Color(0, 0.490196, 0, 0.0117647)

# NEON look: each boid is a comet over a soft halo, both drawn additively (the native sim
# writes their transforms), so crowds add up to bright, blooming cores.
const COMET_SIZE := Vector2i(64, 16)
const HALO_SIZE := 64
# WATER look: each boid pushes down on a wave simulation (a hidden SubViewport running
# wave_sim.gdshader at half resolution, at a fixed 60 steps a second), and water_surface.gdshader
# draws the result. Boids outrun the waves, so each one trails a V-shaped wake.
const WATER_SIM_SCALE := 0.5       # wave grid resolution relative to the screen
const WATER_STEP := 1.0 / 60.0
const WAKE_SIZE := 18.0            # pixels
const WAKE_AMP := 0.0036            # height each boid adds per wave step
const WAVE_SIM_SHADER: Shader = preload("res://Actors/Flock/water/wave_sim.gdshader")
const WATER_SURFACE_SHADER: Shader = preload("res://Actors/Flock/water/water_surface.gdshader")

# DROPLETS and FLUID looks: every boid adds a soft blob to a hidden density field (R = density,
# G/B = density-weighted colour direction), and liquid_surface.gdshader shades the field as
# liquid. The same boid colour mixing as Neon runs, so flocks carry a shared, blending colour.
const LIQUID_SURFACE_SHADER: Shader = preload("res://Actors/Flock/water/liquid_surface.gdshader")
const LIQUID_BLOB := {Style.DROPLETS: 16.0, Style.FLUID: 46.0}         # blob size in screen pixels
const LIQUID_FIELD_SCALE := {Style.DROPLETS: 1.0, Style.FLUID: 0.5}    # field resolution vs screen
const LIQUID_PRESET := {
	Style.DROPLETS: {"iso": 0.35, "slope": 14.0, "height_rate": 1.0, "gloss": 140.0, "spec_power": 3.0, "tint": 0.6,
			"absorb": 0.0, "rim": 0.5, "rim_width": 0.22, "refract_amount": 0.05, "foam_at": 8.0, "foam_amount": 0.7,
			"shadow_amount": 0.6},
	Style.FLUID: {"iso": 0.25, "slope": 9.0, "height_rate": 0.3, "thick_rate": 0.25, "gloss": 70.0, "spec_power": 1.8,
			"tint": 0.75, "absorb": 1.4, "rim": 0.25, "rim_width": 0.5, "refract_amount": 0.08, "foam_at": 14.0,
			"foam_amount": 0.85, "shadow_amount": 0.35,
			"bg_dark": Color(0.01, 0.04, 0.08), "bg_light": Color(0.03, 0.12, 0.18), "caustic_color": Color(0.08, 0.2, 0.26)},
}

const BODY_STRIDE := 12  # 2D transform (8 floats) + color (4 floats)

@export var style: Style = Style.CROW
## Spread each frame's steering across all CPU cores. The result is identical either way.
@export var threaded := true

# steering parameters, set by the sliders
var max_speed := 100.0
var min_speed := 80.0
var target_force := 2.0
var cohesion := 2.0
var alignment := 3.0
var separation := 6.0
var view_distance := 50.0
var avoid_distance := 20.0
var max_flock_size := 15
var stay_on_screen := true
## Steering inertia 0..1: how much of last frame's steering carries over, so turns ease in and out.
var smoothing := 0.92

# per-boid data lives in the native sim
var count := 0
var targets: Array[Vector2] = []
var screen_size := Vector2.ZERO

var _body: MultiMeshInstance2D
var _glow: MultiMeshInstance2D
var random_sampling := true
var _env: WorldEnvironment
var blob_size := 16.0  # DROPLETS / FLUID: size of each boid's blob in the field, in pixels
var materials := {}  # name -> ShaderMaterial of the current look, for tools/snap and tuning
var _water: Node2D  # WATER look: the wave SubViewport and the surface that displays it
var _water_viewport: SubViewport
var _water_time := 0.0
static var _comet_texture: Texture2D
static var _halo_texture: Texture2D
var _sim: RefCounted  # the native BoidSim
var _glow_on := false  # copy of _glow.visible that worker threads may read


func _ready() -> void:
	add_to_group("boids")
	randomize()
	if not ClassDB.class_exists(&"BoidSim"):
		push_error("The native BoidSim extension is not built. Build it once: see native/README.md")
		return
	_sim = ClassDB.instantiate(&"BoidSim")
	_build_layers()


# (Re)create the two MultiMesh layers for the current style: soft circles
# behind (view radius / glow), then the arrows on top.
func _build_layers() -> void:
	for layer in [_glow, _body]:
		if layer != null:
			layer.get_parent().remove_child(layer)
			layer.queue_free()
	materials = {}
	if _water != null:
		remove_child(_water)
		_water.queue_free()
		_water = null
		_water_viewport = null
	if style == Style.NEON:
		_glow = _make_layer(_get_halo_texture(), true, true)
		_body = _make_layer(_get_comet_texture(), true, true)
	elif style == Style.WATER or _is_liquid():
		_glow = _make_layer(_get_halo_texture(), true, true)  # unused, keeps the two-layer structure
		_body = _make_layer(_get_halo_texture(), true, true)  # the wakes / blobs, drawn into a hidden viewport
	else:
		_glow = _make_layer(CROW_CIRCLE, false, false)
		_body = _make_layer(ARROW, true, false)
	_glow_on = style != Style.WATER and not _is_liquid()
	_glow.visible = _glow_on
	if style == Style.CROW:
		_glow.modulate = CROW_GLOW_COLOR
	_set_bloom(style != Style.CROW)
	add_child(_glow)
	if style == Style.WATER:
		_build_water()
	elif _is_liquid():
		blob_size = LIQUID_BLOB[style]
		_build_liquid()
	else:
		add_child(_body)


# The wave simulation viewport (with the boids' wakes drawn into it) and the surface shown on screen.
func _build_water() -> void:
	var screen := get_viewport_rect().size
	var viewport := SubViewport.new()
	viewport.size = Vector2i((screen * WATER_SIM_SCALE).round())
	viewport.use_hdr_2d = true  # 16-bit float, so heights can be negative and fine-grained
	viewport.disable_3d = true
	viewport.transparent_bg = false
	viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED  # stepped by _tick_water()

	var step_rect := ColorRect.new()
	step_rect.size = Vector2(viewport.size)
	var step_material := ShaderMaterial.new()
	step_material.shader = WAVE_SIM_SHADER
	step_rect.material = step_material
	viewport.add_child(step_rect)

	_body.scale = Vector2.ONE * WATER_SIM_SCALE  # boid positions are in screen pixels
	viewport.add_child(_body)

	var surface := ColorRect.new()
	surface.size = screen
	var surface_material := ShaderMaterial.new()
	surface_material.shader = WATER_SURFACE_SHADER
	surface_material.set_shader_parameter("wave", viewport.get_texture())
	surface_material.set_shader_parameter("wave_texel", Vector2(1.0, 1.0) / Vector2(viewport.size))
	surface_material.set_shader_parameter("aspect", screen.x / screen.y)
	surface.material = surface_material

	materials = {"sim": step_material, "surface": surface_material}
	_water = Node2D.new()
	_water.add_child(viewport)
	_water.add_child(surface)
	add_child(_water)
	move_child(_water, 0)  # under everything else
	_water_viewport = viewport
	_water_time = 0.0


func _is_liquid() -> bool:
	return style == Style.DROPLETS or style == Style.FLUID


# Looks where every boid carries a colour that blends with its neighbours'.
func _uses_hue() -> bool:
	return style == Style.NEON or _is_liquid()


# The density-field viewport (the boids' blobs are drawn into it, fresh every frame) and the
# surface that shades it as liquid.
func _build_liquid() -> void:
	var screen := get_viewport_rect().size
	var field_scale: float = LIQUID_FIELD_SCALE[style]
	var viewport := SubViewport.new()
	viewport.size = Vector2i((screen * field_scale).round())
	viewport.use_hdr_2d = true  # float, so the sums can go past 1 and the colour channels can be negative
	viewport.disable_3d = true
	viewport.transparent_bg = false
	viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_body.scale = Vector2.ONE * field_scale  # boid positions are in screen pixels
	viewport.add_child(_body)

	var surface := ColorRect.new()
	surface.size = screen
	var surface_material := ShaderMaterial.new()
	surface_material.shader = LIQUID_SURFACE_SHADER
	surface_material.set_shader_parameter("field", viewport.get_texture())
	surface_material.set_shader_parameter("field_texel", Vector2(1.0, 1.0) / Vector2(viewport.size))
	surface_material.set_shader_parameter("aspect", screen.x / screen.y)
	var preset: Dictionary = LIQUID_PRESET[style]
	for key in preset:
		surface_material.set_shader_parameter(key, preset[key])
	surface.material = surface_material

	materials = {"surface": surface_material}
	_water = Node2D.new()
	_water.add_child(viewport)
	_water.add_child(surface)
	add_child(_water)
	move_child(_water, 0)


# Run one wave step per 1/60 s of real time (never more than one per frame).
func _tick_water(delta: float) -> void:
	_water_time += delta
	if _water_time >= WATER_STEP:
		_water_time = fmod(_water_time, WATER_STEP)
		_water_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


# Size the layers' instance buffers for `count` boids.
func _resize_layers() -> void:
	_body.multimesh.instance_count = 0
	_body.multimesh.instance_count = count
	_glow.multimesh.instance_count = 0
	_glow.multimesh.instance_count = count


func _make_layer(texture: Texture2D, use_colors: bool, additive: bool) -> MultiMeshInstance2D:
	var quad := QuadMesh.new()
	quad.size = texture.get_size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = use_colors
	mm.mesh = quad
	var layer := MultiMeshInstance2D.new()
	layer.multimesh = mm
	layer.texture = texture
	if additive:
		var material := CanvasItemMaterial.new()
		material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		layer.material = material
	return layer


# HDR 2D plus a glow environment, so the bright neon cores bloom. Only while the NEON look is on.
func _set_bloom(on: bool) -> void:
	get_viewport().use_hdr_2d = on
	if on and _env == null:
		var environment := Environment.new()
		environment.background_mode = Environment.BG_CANVAS
		environment.glow_enabled = true
		environment.glow_intensity = 0.6
		environment.glow_strength = 1.0
		environment.glow_bloom = 0.0
		environment.glow_hdr_threshold = 0.9
		environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
		_env = WorldEnvironment.new()
		_env.environment = environment
		add_child(_env)
	elif not on and _env != null:
		remove_child(_env)
		_env.queue_free()
		_env = null


# A streak that is bright and round at its head (+x) and fades away behind it.
static func _get_comet_texture() -> Texture2D:
	if _comet_texture == null:
		var image := Image.create(COMET_SIZE.x, COMET_SIZE.y, false, Image.FORMAT_RGBA8)
		for px_ in COMET_SIZE.x:
			var along := (px_ + 0.5) / COMET_SIZE.x
			for py_ in COMET_SIZE.y:
				var across := ((py_ + 0.5) / COMET_SIZE.y - 0.5) * 2.0
				var width_falloff := pow(maxf(1.0 - across * across, 0.0), 2.0)
				var head := 1.0 if along < 0.88 else maxf(1.0 - pow((along - 0.88) / 0.12, 2.0), 0.0)
				var a := pow(along, 2.2) * width_falloff * head
				image.set_pixel(px_, py_, Color(1, 1, 1, a))
		_comet_texture = ImageTexture.create_from_image(image)
	return _comet_texture


# A soft round blob that fades smoothly to nothing at its edge.
static func _get_halo_texture() -> Texture2D:
	if _halo_texture == null:
		var image := Image.create(HALO_SIZE, HALO_SIZE, false, Image.FORMAT_RGBA8)
		for px_ in HALO_SIZE:
			for py_ in HALO_SIZE:
				var dx := ((px_ + 0.5) / HALO_SIZE - 0.5) * 2.0
				var dy := ((py_ + 0.5) / HALO_SIZE - 0.5) * 2.0
				var a := pow(maxf(1.0 - (dx * dx + dy * dy), 0.0), 2.0)
				image.set_pixel(px_, py_, Color(1, 1, 1, a))
		_halo_texture = ImageTexture.create_from_image(image)
	return _halo_texture


## Replace the flock with `n` boids at random positions heading in random directions.
func spawn(n: int, values: Dictionary = {}) -> void:
	if _sim == null:
		return
	set_values(values)
	screen_size = get_viewport_rect().size
	count = n
	targets.clear()
	_push_native_params()
	_sim.set_look(style, _glow_on, blob_size)
	_sim.set_targets(PackedVector2Array())
	_sim.spawn(n, screen_size, randi())
	_resize_layers()
	_publish_visuals()


## Advance the whole flock by `delta` seconds.
func step(delta: float) -> void:
	if count == 0 or _sim == null:
		return
	if style == Style.WATER:
		_tick_water(delta)
	_push_native_params()
	_sim.set_look(style, _glow_on, blob_size)
	_sim.step(delta)
	_publish_visuals()


func _publish_visuals() -> void:
	_body.multimesh.buffer = _sim.get_body_buffer()
	if _glow_on:
		_glow.multimesh.buffer = _sim.get_glow_buffer()


func _push_native_params() -> void:
	_sim.set_params(max_speed, min_speed, target_force, cohesion, alignment, separation,
			view_distance, avoid_distance, max_flock_size, stay_on_screen, random_sampling, threaded, smoothing)


## Grid cell width in pixels and grid size in cells (for drawing the grid).
func grid_cell_size() -> float:
	return _sim.get_grid_cell_size() if _sim else 0.0


func grid_size() -> Vector2:
	return _sim.get_grid_size() if _sim else Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_released("toggle_view_radius"):
		set_glow(not _glow_on)


## Switch between the crow and neon looks without respawning.
func set_style(new_style: int) -> void:
	if new_style == style:
		return
	style = new_style as Style
	if not is_node_ready():
		return
	_build_layers()
	_resize_layers()
	if count > 0:
		_sim.set_look(style, _glow_on, blob_size)
		_sim.refresh_visuals()
		_publish_visuals()


func set_glow(on: bool) -> void:
	if style == Style.WATER or _is_liquid():
		return  # no glow layer in these looks
	_glow_on = on
	_glow.visible = on


func set_random_sampling(on: bool) -> void:
	random_sampling = on


func is_glow_on() -> bool:
	return _glow_on


func add_target(target_position: Vector2) -> void:
	targets.append(target_position)
	_sim.set_targets(PackedVector2Array(targets))


func clear_targets() -> void:
	targets.clear()
	_sim.set_targets(PackedVector2Array())


func set_values(params: Dictionary) -> void:
	for param in params.keys():
		set(param, params[param])


func set_max_speed(value: float) -> void:
	max_speed = value


func set_smoothing(value: float) -> void:
	smoothing = value


func set_min_speed(value: float) -> void:
	min_speed = value


func set_target_force(value: float) -> void:
	target_force = value


func set_cohesion(value: float) -> void:
	cohesion = value


func set_alignment(value: float) -> void:
	alignment = value


func set_separation(value: float) -> void:
	separation = value


func set_view_distance(value: float) -> void:
	view_distance = value


func set_avoid_distance(value: float) -> void:
	avoid_distance = value


func set_max_flock_size(value: float) -> void:
	max_flock_size = int(value)
