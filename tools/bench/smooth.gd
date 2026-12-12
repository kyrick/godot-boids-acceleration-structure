extends Node
## Measures how jerky heading changes are: average, and 99th percentile, of the turn per frame.
## usage: godot --headless --path . res://tools/bench/smooth.tscn -- <smoothing>
var flock
var prev := PackedFloat32Array()
var turns := PackedFloat32Array()
var f := 0
func _ready():
	seed(1)
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = 2000
	add_child(main)
	flock = main.get_node("Boids")
	flock.smoothing = float(OS.get_cmdline_user_args()[0])
func _physics_process(_d): pass
func _process(_d):
	f += 1
	if not flock.is_native(): return
	var v: PackedVector2Array = flock._sim.get_velocities()
	if f > 120:
		for i in 500:
			var a := v[i].angle()
			if prev.size() == 500: turns.append(absf(angle_difference(prev[i], a)))
	prev.resize(500)
	for i in 500: prev[i] = v[i].angle()
	if f == 420:
		turns.sort()
		var sum := 0.0
		for t in turns: sum += t
		print("SMOOTH s=%s mean turn %.4f rad/frame  p99 %.4f  max %.4f" % [OS.get_cmdline_user_args()[0], sum / turns.size(), turns[int(turns.size() * 0.99)], turns[-1]])
		get_tree().quit()
