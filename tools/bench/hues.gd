extends Node
## Does the colour variety survive? Prints the hue histogram (12 bins) as time passes.
## usage: godot --path . res://tools/bench/hues.tscn -- [boids] [seconds]   (runs the GDScript sim)
var flock
var f := 0
func _ready():
	seed(5)
	var a := OS.get_cmdline_user_args()
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = int(a[0]) if a.size() > 0 else 3000
	flock = main.get_node("Boids")
	flock.use_native = false  # before the scene starts, so it spawns on the GDScript path
	add_child(main)
	flock.set_style(1)
func _process(_d):
	f += 1
	if f % 900 == 0:
		var bins := PackedInt32Array(); bins.resize(12)
		var sx := 0.0; var sy := 0.0
		for i in flock.count:
			var ang: float = atan2(flock.hue_y[i], flock.hue_x[i])
			bins[int((ang + PI) / TAU * 12.0) % 12] += 1
			sx += flock.hue_x[i]; sy += flock.hue_y[i]
		var r: float = Vector2(sx, sy).length() / flock.count
		print("HUES t=%ds R=%.2f bins=%s" % [f / 60, r, bins])
	if f >= 3600: get_tree().quit()
