extends Node2D
## Every boid as plain data. There is no node per boid: positions, velocities
## and highlight values live in flat packed arrays, step() simulates them all in
## one loop, and they are drawn with two MultiMesh layers (one draw call each).
##
## The sliders drive it through the "boids" group (set_cohesion(), ...).

enum Style { CROW, NEON, WATER, DROPLETS, FLUID }

const AccelStruct = preload("res://Nodes/AccelStruct/AccelStructure.gd")
const ARROW: Texture2D = preload("res://Actors/Crow/sprites/arrow3.png")
const CROW_CIRCLE: Texture2D = preload("res://Actors/Crow/sprites/circle.png")

# Body arrow, relative to the boid: offset along its heading, scale, and the
# quarter turn that makes the arrow image point forward.
const ARROW_OFFSET := 1.61354
const ARROW_SCALE := 0.4
# Soft circle behind each crow (its view radius).
const CROW_GLOW_SCALE := 0.15
const CROW_GLOW_COLOR := Color(0, 0.490196, 0, 0.0117647)

# NEON look: each boid is a comet (a streak that stretches with speed) over a soft
# halo, both drawn additively, so crowds add up to bright, blooming cores. The colour
# follows how crowded the boid's surroundings are.
const NEON_TAIL_BASE := 10.0   # streak length in pixels at rest ...
const NEON_TAIL_PER_SPEED := 0.22  # ... plus this much per unit of speed
const NEON_WIDTH := 7.0
const NEON_HALO_SIZE := 44.0
const COMET_SIZE := Vector2i(64, 16)
const HALO_SIZE := 64
# NEON colour mixing: every boid carries a colour (an angle on the colour wheel, kept as
# a unit vector so averaging works) and each frame moves toward the average colour of the
# boids around it. Flocks settle on one colour, merging flocks blend theirs, and boids
# that wander off alone drift toward new ones.
const COLOUR_MIX_RATE := 4.0       # how fast a boid takes on its surroundings' colour (per second)
const COLOUR_JITTER := 0.03        # random hue walk, radians per frame (flocks slowly shift)
const COLOUR_LONER_JITTER := 0.18  # same for boids with almost nobody around
const COLOUR_SOURCE_RATE := 1.0    # pull toward the drifting colour field (per second), so variety never dies out
const COLOUR_LONER_COUNT := 3      # "almost nobody": this many boids or fewer in the 3x3 cells
const PALETTE_HUES := 64
const PALETTE_CROWD_STEPS := 32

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
const SCREEN_AVOID_FORCE := 10.0  # push at the very edge; it ramps up linearly across WALL_MARGIN
const WALL_MARGIN := 110.0
## Boids per worker-thread task. Small enough to balance crowded and empty areas.
## Moving a boid is so cheap that below this many boids, handing it to threads costs more than it saves.
const PARALLEL_MOVE_MIN := 2000
const CHUNK_SIZE := 64

@export var style: Style = Style.CROW
## Spread each frame's steering across all CPU cores. The result is identical either way.
@export var threaded := true
## Run the simulation in the native BoidSim extension (native/, built with scons) when it
## is available. Same behaviour as the GDScript code below, which stays as the fallback.
@export var use_native := true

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

# per-boid data
var count := 0
var px := PackedFloat32Array()
var py := PackedFloat32Array()
var vx := PackedFloat32Array()
var vy := PackedFloat32Array()
var sax := PackedFloat32Array()  # each boid's smoothed steering, carried between frames
var say := PackedFloat32Array()
var _next_vx := PackedFloat32Array()  # velocities being computed this frame
var _next_vy := PackedFloat32Array()
var highlight := PackedFloat32Array()
var flock_size := PackedInt32Array()

var targets: Array[Vector2] = []
var screen_size := Vector2.ZERO
var accel := AccelStruct.new()

var _body: MultiMeshInstance2D
var _glow: MultiMeshInstance2D
var _body_buf := PackedFloat32Array()
var _glow_buf := PackedFloat32Array()
var _delta := 0.0
var _frame := 0
var _colour_time := 0.0  # seconds, drives the drifting colour field
## Pick a varied sample of the neighbours when there are more than max_flock_size,
## instead of always the same ones. Off keeps the fixed, nearest-cells-first order.
var random_sampling := true
var _palette := PackedColorArray()  # (colour angle, crowding) -> neon colour
var hue_x := PackedFloat32Array()  # each boid's colour, as cos / sin of its angle on the colour wheel
var hue_y := PackedFloat32Array()
var _cell_hue_x := PackedFloat32Array()  # per grid cell: sum of the boids' colour vectors
var _cell_hue_y := PackedFloat32Array()
var _env: WorldEnvironment
var blob_size := 16.0  # DROPLETS / FLUID: size of each boid's blob in the field, in pixels
var materials := {}  # name -> ShaderMaterial of the current look, for tools/snap and tuning
var _water: Node2D  # WATER look: the wave SubViewport and the surface that displays it
var _water_viewport: SubViewport
var _water_time := 0.0
static var _comet_texture: Texture2D
static var _halo_texture: Texture2D
var _sim: RefCounted  # the native BoidSim, or null when running the GDScript version
var _glow_on := false  # copy of _glow.visible that worker threads may read


func _ready() -> void:
	add_to_group("boids")
	randomize()
	_build_palette()
	if use_native and ClassDB.class_exists(&"BoidSim"):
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
	_body_buf.resize(count * BODY_STRIDE)
	_glow_buf.resize(count * (8 if style == Style.CROW else BODY_STRIDE))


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


# Neon colours: the hue is the boid's colour angle, the brightness follows how crowded its
# surroundings are (loners are dim, flocks glow). Values above 1 are intentional (HDR):
# they are what makes the bloom. Index: hue_step * PALETTE_CROWD_STEPS + crowd_step.
func _build_palette() -> void:
	_palette.resize(PALETTE_HUES * PALETTE_CROWD_STEPS)
	for hd in PALETTE_HUES:
		var hue := (hd + 0.5) / PALETTE_HUES
		for cs in PALETTE_CROWD_STEPS:
			var crowd := cs / float(PALETTE_CROWD_STEPS - 1)
			var c := Color.from_hsv(hue, 0.8 - 0.25 * crowd, 0.35 + 0.65 * crowd)
			var boost := 0.75 + 0.45 * crowd
			_palette[hd * PALETTE_CROWD_STEPS + cs] = Color(c.r * boost, c.g * boost, c.b * boost, 1.0)


## Replace the flock with `n` boids at random positions heading in random directions.
func spawn(n: int, values: Dictionary = {}) -> void:
	set_values(values)
	screen_size = get_viewport_rect().size
	count = n
	targets.clear()
	if _sim:
		_push_native_params()
		_sim.set_look(style, _glow_on, blob_size)
		_sim.set_targets(PackedVector2Array())
		_sim.spawn(n, screen_size, randi())
		_resize_layers()
		_publish_visuals()
		return
	px.resize(n)
	py.resize(n)
	vx.resize(n)
	vy.resize(n)
	_next_vx.resize(n)
	_next_vy.resize(n)
	sax.resize(n)
	say.resize(n)
	sax.fill(0.0)
	say.fill(0.0)
	highlight.resize(n)
	flock_size.resize(n)
	hue_x.resize(n)
	hue_y.resize(n)
	highlight.fill(0.0)
	flock_size.fill(0)
	for i in n:
		px[i] = randf_range(0, screen_size.x)
		py[i] = randf_range(0, screen_size.y)
		var v := Vector2(randf_range(-1, 1), randf_range(-1, 1)).normalized() * max_speed
		vx[i] = v.x
		vy[i] = v.y
		var hue_angle := randf() * TAU
		hue_x[i] = cos(hue_angle)
		hue_y[i] = sin(hue_angle)

	_resize_layers()
	_next_vx.fill(0.0)
	_next_vy.fill(0.0)
	_draw_range(0, n)
	_publish_visuals()


## Advance the whole flock by `delta` seconds.
##
## Everyone moves first, then everyone looks around and steers using that same
## snapshot, so the result doesn't depend on the order boids are processed in
## (and the steering can run on many threads at once).
func step(delta: float) -> void:
	if count == 0:
		return
	if style == Style.WATER:
		_tick_water(delta)
	if _sim:
		_push_native_params()
		_sim.set_look(style, _glow_on, blob_size)
		_sim.step(delta)
		_publish_visuals()
		return

	accel.configure(screen_size, view_distance, px, py, vx, vy)
	_delta = delta
	_frame = (_frame + 1) & 0xffff
	_colour_time += _delta
	var chunks := ceili(float(count) / CHUNK_SIZE)
	var parallel := threaded and chunks > 1

	# move everyone and find their grid cells, then bucket them (serial), then steer
	_run(_move_chunk, chunks, parallel and count >= PARALLEL_MOVE_MIN, "boid movement")
	accel.bucket()
	if _uses_hue():
		accel.sum_by_cell(hue_x, hue_y, _cell_hue_x, _cell_hue_y)
	_run(_steer_chunk, chunks, parallel, "boid steering")

	# the new velocities become the current ones
	var swap_x := vx
	var swap_y := vy
	vx = _next_vx
	vy = _next_vy
	_next_vx = swap_x
	_next_vy = swap_y

	_publish_visuals()


# Run `work` for chunks 0..chunks-1, spread over the worker threads (the frame waits for all of them).
func _run(work: Callable, chunks: int, parallel: bool, description: String) -> void:
	if parallel:
		var task := WorkerThreadPool.add_group_task(work, chunks, -1, true, description)
		WorkerThreadPool.wait_for_group_task_completion(task)
	else:
		for chunk in chunks:
			work.call(chunk)


# Move boids [chunk * CHUNK_SIZE, ...) by their velocity and note which grid cell they are in.
func _move_chunk(chunk: int) -> void:
	var first := chunk * CHUNK_SIZE
	var last := mini(first + CHUNK_SIZE, count)
	var delta := _delta
	var wrap := not stay_on_screen
	for i in range(first, last):
		px[i] += vx[i] * delta
		py[i] += vy[i] * delta
		if wrap:
			px[i] = wrapf(px[i], 0, screen_size.x)
			py[i] = wrapf(py[i], 0, screen_size.y)
	accel.compute_cells(first, last)


# Steer boids [chunk * CHUNK_SIZE, ...) and update their drawing data. Only reads
# shared state and only writes to those boids' own slots, so chunks can run in parallel.
func _steer_chunk(chunk: int) -> void:
	var first := chunk * CHUNK_SIZE
	var last := mini(first + CHUNK_SIZE, count)
	var out := PackedFloat32Array()
	out.resize(6)
	var ranges := PackedInt32Array()
	ranges.resize(64)
	var have_targets := not targets.is_empty()
	var shuffled := random_sampling
	var frame := _frame
	var neon := _uses_hue()  # colour mixing runs for every look that has boid colours
	var mix := PackedFloat32Array()
	mix.resize(3)
	# each boid updates its colour every other frame, at twice the strength
	var mix_k := 1.0 - exp(-COLOUR_MIX_RATE * 2.0 * _delta)
	var source_k := 1.0 - exp(-COLOUR_SOURCE_RATE * 2.0 * _delta)

	for i in range(first, last):
		var x := px[i]
		var y := py[i]

		# a wall push that ramps up over a wide margin, so boids curve away well before the edge
		var avoid_x := 0.0
		var avoid_y := 0.0
		if stay_on_screen:
			avoid_x = (maxf(WALL_MARGIN - x, 0.0) - maxf(WALL_MARGIN - (screen_size.x - x), 0.0)) / WALL_MARGIN * SCREEN_AVOID_FORCE
			avoid_y = (maxf(WALL_MARGIN - y, 0.0) - maxf(WALL_MARGIN - (screen_size.y - y), 0.0)) / WALL_MARGIN * SCREEN_AVOID_FORCE

		if shuffled:
			flock_size[i] = accel.query_shuffled(i, view_distance, avoid_distance, max_flock_size, out, ranges, frame)
		else:
			flock_size[i] = accel.query(i, view_distance, avoid_distance, max_flock_size, out, ranges)

		if neon and (i + frame) & 1 == 0:
			# take on the colour of the surroundings, plus a little random walk
			accel.neighbourhood_sums(i, _cell_hue_x, _cell_hue_y, mix)
			var hx0 := hue_x[i]
			var hy0 := hue_y[i]
			var around := sqrt(mix[0] * mix[0] + mix[1] * mix[1])
			var alone := mix[2] <= COLOUR_LONER_COUNT
			if around > 0.0001 and not alone:
				hx0 += (mix[0] / around - hx0) * mix_k
				hy0 += (mix[1] / around - hy0) * mix_k
			# Averaging with neighbours only ever merges colours, so on its own everything ends up
			# one colour. A slowly drifting colour field across the screen keeps feeding in new hues.
			var field := (x * 0.0042 + y * 0.0031) + 1.6 * sin(y * 0.0021 + _colour_time * 0.07) + _colour_time * 0.05
			hx0 += (cos(field) - hx0) * source_k
			hy0 += (sin(field) - hy0) * source_k
			var rnd := float((((i * 73856093) ^ (frame * 19349663)) >> 5) & 1023) / 511.5 - 1.0
			var turn := rnd * (COLOUR_LONER_JITTER if alone else COLOUR_JITTER)
			# (a turn this small: cos ~ 1, sin ~ turn, and we normalize below anyway)
			var nx := hx0 - hy0 * turn
			var ny := hy0 + hx0 * turn
			var norm := sqrt(nx * nx + ny * ny)
			if norm > 0.0001:
				hue_x[i] = nx / norm
				hue_y[i] = ny / norm

		var acceleration := Vector2(out[2], out[3]) * alignment \
				+ Vector2(out[0], out[1]) * cohesion \
				+ Vector2(out[4], out[5]) * separation \
				+ Vector2(avoid_x, avoid_y)
		if have_targets:
			var pos := Vector2(x, y)
			var target_dirs := Vector2.ZERO
			for target in targets:
				target_dirs += pos.direction_to(target)
			acceleration += target_dirs / targets.size() * target_force

		# ease toward the new steering instead of snapping to it
		acceleration = acceleration + (Vector2(sax[i], say[i]) - acceleration) * smoothing
		sax[i] = acceleration.x
		say[i] = acceleration.y

		var velocity := (Vector2(vx[i], vy[i]) + acceleration).limit_length(max_speed)
		var speed := velocity.length()
		if speed < min_speed and speed > 0.0001:
			velocity *= min_speed / speed  # continuous: speed never jumps, it is just held at the minimum
		_next_vx[i] = velocity.x
		_next_vy[i] = velocity.y

	_draw_range(first, last)


func _publish_visuals() -> void:
	if _sim:
		_body.multimesh.buffer = _sim.get_body_buffer()
		if _glow_on:
			_glow.multimesh.buffer = _sim.get_glow_buffer()
		return
	_body.multimesh.buffer = _body_buf
	if _glow_on:
		_glow.multimesh.buffer = _glow_buf


func _push_native_params() -> void:
	_sim.set_params(max_speed, min_speed, target_force, cohesion, alignment, separation,
			view_distance, avoid_distance, max_flock_size, stay_on_screen, random_sampling, threaded, smoothing)


## True when the native extension is running the simulation.
func is_native() -> bool:
	return _sim != null


## Grid cell width in pixels and grid size in cells (for drawing the grid).
func grid_cell_size() -> float:
	return _sim.get_grid_cell_size() if _sim else accel.cell_size


func grid_size() -> Vector2:
	return _sim.get_grid_size() if _sim else accel.size


# Write boids [first, last)'s transform and color into the MultiMesh buffers,
# using the velocities computed this frame (_next_vx) and the highlight fade.
func _draw_range(first: int, last: int) -> void:
	var neon := style == Style.NEON
	var water := style == Style.WATER
	var liquid := _is_liquid()
	var palette := _palette
	var draw_glow := _glow_on
	var body := _body_buf
	var glow := _glow_buf
	var max_flock := float(max_flock_size)

	for i in range(first, last):
		var x := px[i]
		var y := py[i]
		var hx := _next_vx[i]
		var hy := _next_vy[i]
		if hx == 0.0 and hy == 0.0:
			hx = vx[i]
			hy = vy[i]
		var heading := atan2(hy, hx)
		var c := cos(heading)
		var s := sin(heading)

		# fade the highlight in while the boid is in a flock, out while it isn't
		var h := highlight[i]
		var n := flock_size[i]
		if n and h < float(n) / max_flock:
			h += 0.01
		elif h > 0:
			h -= 0.01
		highlight[i] = h

		if liquid:
			var lb := i * BODY_STRIDE
			var blob := blob_size / HALO_SIZE
			body[lb] = blob
			body[lb + 1] = 0.0
			body[lb + 2] = 0.0
			body[lb + 3] = x
			body[lb + 4] = 0.0
			body[lb + 5] = blob
			body[lb + 6] = 0.0
			body[lb + 7] = y
			body[lb + 8] = 1.0  # density; the next two add up to the local flock's colour direction
			body[lb + 9] = hue_x[i]
			body[lb + 10] = hue_y[i]
			body[lb + 11] = 1.0
			continue

		if water:
			var wb := i * BODY_STRIDE
			var wake := WAKE_SIZE / HALO_SIZE
			body[wb] = wake
			body[wb + 1] = 0.0
			body[wb + 2] = 0.0
			body[wb + 3] = x
			body[wb + 4] = 0.0
			body[wb + 5] = wake
			body[wb + 6] = 0.0
			body[wb + 7] = y
			body[wb + 8] = WAKE_AMP
			body[wb + 9] = 0.0
			body[wb + 10] = 0.0
			body[wb + 11] = 1.0
			continue

		if neon:
			var speed := sqrt(hx * hx + hy * hy)
			var crowd := clampf(h, 0.0, 1.0)
			var hue_t := (atan2(hue_y[i], hue_x[i]) + PI) / TAU
			var tint := palette[int(hue_t * (PALETTE_HUES - 0.001)) * PALETTE_CROWD_STEPS + int(crowd * (PALETTE_CROWD_STEPS - 0.001))]
			var length := NEON_TAIL_BASE + speed * NEON_TAIL_PER_SPEED
			var tail_x := length / COMET_SIZE.x
			var tail_y := NEON_WIDTH / COMET_SIZE.y
			var nb := i * BODY_STRIDE
			body[nb] = c * tail_x
			body[nb + 1] = -s * tail_y
			body[nb + 2] = 0.0
			body[nb + 3] = x - c * length * 0.4
			body[nb + 4] = s * tail_x
			body[nb + 5] = c * tail_y
			body[nb + 6] = 0.0
			body[nb + 7] = y - s * length * 0.4
			body[nb + 8] = tint.r
			body[nb + 9] = tint.g
			body[nb + 10] = tint.b
			body[nb + 11] = 1.0
			if draw_glow:
				var halo := NEON_HALO_SIZE / HALO_SIZE
				glow[nb] = halo
				glow[nb + 1] = 0.0
				glow[nb + 2] = 0.0
				glow[nb + 3] = x
				glow[nb + 4] = 0.0
				glow[nb + 5] = halo
				glow[nb + 6] = 0.0
				glow[nb + 7] = y
				var halo_alpha := 0.012 + 0.03 * crowd
				glow[nb + 8] = tint.r
				glow[nb + 9] = tint.g
				glow[nb + 10] = tint.b
				glow[nb + 11] = halo_alpha
			continue

		var color := Color(0, h, 0)
		if draw_glow:
			var g := i * 8
			glow[g] = CROW_GLOW_SCALE
			glow[g + 1] = 0.0
			glow[g + 2] = 0.0
			glow[g + 3] = x
			glow[g + 4] = 0.0
			glow[g + 5] = CROW_GLOW_SCALE
			glow[g + 6] = 0.0
			glow[g + 7] = y

		# the arrow sprite: turned a quarter turn, scaled, and nudged along the heading.
		# (A QuadMesh is upside down compared to a Sprite2D, hence the +c / +s in the second axis.)
		var b := i * BODY_STRIDE
		body[b] = -ARROW_SCALE * s
		body[b + 1] = ARROW_SCALE * c
		body[b + 2] = 0.0
		body[b + 3] = x + ARROW_OFFSET * c
		body[b + 4] = ARROW_SCALE * c
		body[b + 5] = ARROW_SCALE * s
		body[b + 6] = 0.0
		body[b + 7] = y + ARROW_OFFSET * s
		body[b + 8] = color.r
		body[b + 9] = color.g
		body[b + 10] = color.b
		body[b + 11] = 1.0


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
		if _sim:
			_sim.set_look(style, _glow_on, blob_size)
			_sim.refresh_visuals()
		else:
			_draw_range(0, count)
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
	if _sim:
		_sim.set_targets(PackedVector2Array(targets))


func clear_targets() -> void:
	targets.clear()
	if _sim:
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
