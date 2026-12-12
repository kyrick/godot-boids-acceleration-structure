extends Node2D
## Every boid as plain data. There is no node per boid: positions, velocities
## and highlight values live in flat packed arrays, step() simulates them all in
## one loop, and they are drawn with two MultiMesh layers (one draw call each).
##
## The sliders drive it through the "boids" group (set_cohesion(), ...).

enum Style { CROW, STARLING }

const AccelStruct = preload("res://Nodes/AccelStruct/AccelStructure.gd")
const ARROW: Texture2D = preload("res://Actors/Crow/sprites/arrow3.png")
const CROW_CIRCLE: Texture2D = preload("res://Actors/Crow/sprites/circle.png")
const STARLING_CIRCLE: Texture2D = preload("res://Actors/Starling/sprites/circle.png")

# Body arrow, relative to the boid: offset along its heading, scale, and the
# quarter turn that makes the arrow image point forward.
const ARROW_OFFSET := 1.61354
const ARROW_SCALE := 0.4
# Soft circle behind each boid (the crows' view radius / the starlings' glow).
const CROW_GLOW_SCALE := 0.15
const CROW_GLOW_COLOR := Color(0, 0.490196, 0, 0.0117647)
const STARLING_GLOW_SCALE := 0.192159

const BODY_STRIDE := 12  # 2D transform (8 floats) + color (4 floats)
const SCREEN_AVOID_FORCE := 10.0
## Boids per worker-thread task. Small enough to balance crowded and empty areas.
## Moving a boid is so cheap that below this many boids, handing it to threads costs more than it saves.
const PARALLEL_MOVE_MIN := 2000
const CHUNK_SIZE := 64

@export var style: Style = Style.CROW
## Spread each frame's steering across all CPU cores. The result is identical either way.
@export var threaded := true

# steering parameters, set by the sliders
var max_speed := 100.0
var min_speed := 80.0
var target_force := 2.0
var cohesion := 2.0
var alignment := 3.0
var separation := 5.0
var view_distance := 50.0
var avoid_distance := 15.0
var max_flock_size := 15
var stay_on_screen := true

# per-boid data
var count := 0
var px := PackedFloat32Array()
var py := PackedFloat32Array()
var vx := PackedFloat32Array()
var vy := PackedFloat32Array()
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
## Pick a varied sample of the neighbours when there are more than max_flock_size,
## instead of always the same ones. Off keeps the fixed, nearest-cells-first order.
var random_sampling := false
var _glow_on := false  # copy of _glow.visible that worker threads may read


func _ready() -> void:
	add_to_group("boids")
	randomize()
	_build_layers()


# (Re)create the two MultiMesh layers for the current style: soft circles
# behind (view radius / glow), then the arrows on top.
func _build_layers() -> void:
	for layer in [_glow, _body]:
		if layer != null:
			remove_child(layer)
			layer.queue_free()
	_glow = _make_layer(CROW_CIRCLE if style == Style.CROW else STARLING_CIRCLE, style == Style.STARLING)
	_body = _make_layer(ARROW, true)
	_glow_on = style == Style.CROW
	_glow.visible = _glow_on
	if style == Style.CROW:
		_glow.modulate = CROW_GLOW_COLOR
	add_child(_glow)
	add_child(_body)


# Size the layers' instance buffers for `count` boids.
func _resize_layers() -> void:
	_body.multimesh.instance_count = 0
	_body.multimesh.instance_count = count
	_glow.multimesh.instance_count = 0
	_glow.multimesh.instance_count = count
	_body_buf.resize(count * BODY_STRIDE)
	_glow_buf.resize(count * (BODY_STRIDE if style == Style.STARLING else 8))


func _make_layer(texture: Texture2D, use_colors: bool) -> MultiMeshInstance2D:
	var quad := QuadMesh.new()
	quad.size = texture.get_size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = use_colors
	mm.mesh = quad
	var layer := MultiMeshInstance2D.new()
	layer.multimesh = mm
	layer.texture = texture
	return layer


## Replace the flock with `n` boids at random positions heading in random directions.
func spawn(n: int, values: Dictionary = {}) -> void:
	set_values(values)
	screen_size = get_viewport_rect().size
	count = n
	targets.clear()
	px.resize(n)
	py.resize(n)
	vx.resize(n)
	vy.resize(n)
	_next_vx.resize(n)
	_next_vy.resize(n)
	highlight.resize(n)
	flock_size.resize(n)
	highlight.fill(0.0)
	flock_size.fill(0)
	for i in n:
		px[i] = randf_range(0, screen_size.x)
		py[i] = randf_range(0, screen_size.y)
		var v := Vector2(randf_range(-1, 1), randf_range(-1, 1)).normalized() * max_speed
		vx[i] = v.x
		vy[i] = v.y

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

	accel.configure(screen_size, view_distance, px, py, vx, vy)
	_delta = delta
	_frame = (_frame + 1) & 0xffff
	var chunks := ceili(float(count) / CHUNK_SIZE)
	var parallel := threaded and chunks > 1

	# move everyone and find their grid cells, then bucket them (serial), then steer
	_run(_move_chunk, chunks, parallel and count >= PARALLEL_MOVE_MIN, "boid movement")
	accel.bucket()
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

	for i in range(first, last):
		var x := px[i]
		var y := py[i]

		var avoid_x := 0.0
		var avoid_y := 0.0
		if stay_on_screen:
			if x - avoid_distance < 0:
				avoid_x = 1.0
			elif x + avoid_distance > screen_size.x:
				avoid_x = -1.0
			if y - avoid_distance < 0:
				avoid_y = 1.0
			elif y + avoid_distance > screen_size.y:
				avoid_y = -1.0
			if avoid_x != 0.0 or avoid_y != 0.0:
				var mag := sqrt(avoid_x * avoid_x + avoid_y * avoid_y)
				avoid_x = avoid_x / mag * SCREEN_AVOID_FORCE
				avoid_y = avoid_y / mag * SCREEN_AVOID_FORCE

		if shuffled:
			flock_size[i] = accel.query_shuffled(i, view_distance, avoid_distance, max_flock_size, out, ranges, frame)
		else:
			flock_size[i] = accel.query(i, view_distance, avoid_distance, max_flock_size, out, ranges)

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

		var velocity := (Vector2(vx[i], vy[i]) + acceleration).limit_length(max_speed)
		if velocity.length() <= min_speed:
			velocity = (velocity * min_speed).limit_length(max_speed)
		_next_vx[i] = velocity.x
		_next_vy[i] = velocity.y

	_draw_range(first, last)


func _publish_visuals() -> void:
	_body.multimesh.buffer = _body_buf
	if _glow_on:
		_glow.multimesh.buffer = _glow_buf


# Write boids [first, last)'s transform and color into the MultiMesh buffers,
# using the velocities computed this frame (_next_vx) and the highlight fade.
func _draw_range(first: int, last: int) -> void:
	var starling := style == Style.STARLING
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

		var color: Color
		if starling:
			# hue follows the heading, measured from the screen's origin in the boid's own frame
			var local_origin := Vector2(-x, -y).rotated(-heading)
			var hue := (rad_to_deg((Vector2(hx, hy) - local_origin).angle()) + 180.0) / 360.0
			color = Color.from_hsv(hue, 1, 1)
			if draw_glow:
				var g := i * BODY_STRIDE
				var gc := Color.from_hsv(hue, 1, 1, h / 100.0)
				glow[g] = STARLING_GLOW_SCALE
				glow[g + 1] = 0.0
				glow[g + 2] = 0.0
				glow[g + 3] = x
				glow[g + 4] = 0.0
				glow[g + 5] = STARLING_GLOW_SCALE
				glow[g + 6] = 0.0
				glow[g + 7] = y
				glow[g + 8] = gc.r
				glow[g + 9] = gc.g
				glow[g + 10] = gc.b
				glow[g + 11] = gc.a
		else:
			color = Color(0, h, 0)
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


## Switch between the crow and starling looks without respawning.
func set_style(new_style: int) -> void:
	if new_style == style:
		return
	style = new_style as Style
	if not is_node_ready():
		return
	_build_layers()
	_resize_layers()
	if count > 0:
		_draw_range(0, count)
		_publish_visuals()


func set_glow(on: bool) -> void:
	_glow_on = on
	_glow.visible = on


func set_random_sampling(on: bool) -> void:
	random_sampling = on


func is_glow_on() -> bool:
	return _glow_on


func add_target(target_position: Vector2) -> void:
	targets.append(target_position)


func clear_targets() -> void:
	targets.clear()


func set_values(params: Dictionary) -> void:
	for param in params.keys():
		set(param, params[param])


func set_max_speed(value: float) -> void:
	max_speed = value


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
