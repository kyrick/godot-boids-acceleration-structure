extends Node2D

const AccelStruct = preload("res://Nodes/AccelStruct/AccelStructure.gd")

@export var starting_boids: int = 20
@export var Boid: PackedScene 

@onready var screen_size: = get_viewport_rect().size

var accel_struct := AccelStruct.new()
var boids = []


func _ready():
	init_boids()


func _process(delta):
	if boids.is_empty():
		return

	# rebuild the accel_struct for the entire scene
	build_struct()

	$Grid.struct_scale = accel_struct.cell_size
	$Grid.struct_size = accel_struct.size

	# move the boids
	process_boids(delta)


func init_boids():
	var initial_boid_values = $ControlsUI.get_current_values()
	
	# initialize the boids
	for _i in starting_boids:
		randomize()
		var boid = Boid.instantiate()
		var init_pos: = Vector2(randf_range(0, screen_size.x), randf_range(0, screen_size.y))
		boid.position = init_pos
		boid.add_to_group("boids")
		boid.set_values(initial_boid_values)
		boids.append(boid)
		$Boids.add_child(boid)


func build_struct():
	accel_struct.configure(screen_size, boids[0].view_distance, boids.size())
	for i in boids.size():
		accel_struct.set_body(i, boids[i].position, boids[i].velocity)
	accel_struct.rebuild()


func process_boids(delta):
	for i in boids.size():
		var boid = boids[i]
		var vectors = accel_struct.query(i, boid.view_distance, boid.avoid_distance, boid.max_flock_size)
		boid.process(delta, vectors)
		# later boids see this boid's new position and velocity
		accel_struct.update_body(i, boid.position, boid.velocity)


func reset_boids():
	# delete all curent boids
	for _i in boids.size():
		var boid = boids.pop_back()
		boid.queue_free()

	init_boids()


func reset_simulation():
	# delete all curent boids
	for _i in boids.size():
		var boid = boids.pop_back()
		boid.queue_free()

	# factory reset controls
	$ControlsUI.reset()

	init_boids()


func _unhandled_input(event: InputEvent):
	if event.is_action_released('toggle_controls'):
		$ControlsUI.visible = not $ControlsUI.visible
	elif event.is_action_released('exit'):
		get_tree().quit()
	elif event.is_action_released('toggle_grid'):
		$Grid.visible = not $Grid.visible
	elif event.is_action_released("reset_boids"):
		call_deferred("reset_boids")
	elif event.is_action_released("reset_simulation"):
		call_deferred("reset_simulation")
