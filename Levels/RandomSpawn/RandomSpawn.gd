extends Node2D

@export var starting_boids: int = 20


func _ready():
	init_boids()


func _process(delta):
	$Boids.step(delta)

	$Grid.struct_scale = $Boids.accel.cell_size
	$Grid.struct_size = $Boids.accel.size


func init_boids():
	$Boids.spawn(starting_boids, $ControlsUI.get_current_values())


func reset_boids():
	init_boids()


func reset_simulation():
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
