extends Node2D

@export var starting_boids: int = 20

@onready var flock: Node2D = $Boids
@onready var _default_boids := starting_boids


func _ready():
	$ControlsUI.sim = self
	init_boids()


func _process(delta):
	flock.step(delta)

	$Grid.struct_scale = flock.grid_cell_size()
	$Grid.struct_size = flock.grid_size()


func init_boids():
	flock.spawn(starting_boids, $ControlsUI.get_current_values())


func set_boid_count(count: int):
	starting_boids = count
	init_boids()


func set_grid_visible(on: bool):
	$Grid.visible = on


func is_grid_visible() -> bool:
	return $Grid.visible


func reset_boids():
	init_boids()


func reset_simulation():
	# factory reset controls
	starting_boids = _default_boids
	$ControlsUI.reset()

	init_boids()


func _unhandled_input(event: InputEvent):
	if event.is_action_released('toggle_controls'):
		$ControlsUI.visible = not $ControlsUI.visible
	elif event.is_action_released('exit'):
		get_tree().quit()
	elif event.is_action_released('toggle_grid'):
		set_grid_visible(not is_grid_visible())
	elif event.is_action_released("reset_boids"):
		call_deferred("reset_boids")
	elif event.is_action_released("reset_simulation"):
		call_deferred("reset_simulation")
