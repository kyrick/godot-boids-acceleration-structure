extends Node
## Does the colour variety survive? Prints the hue histogram (12 bins) as time passes.
## usage: godot --path . res://tools/bench/hues.tscn -- [boids] [seconds]   
var flock
var f := 0
func _ready():
	seed(5)
	var a := OS.get_cmdline_user_args()
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = int(a[0]) if a.size() > 0 else 3000
	flock = main.get_node("Boids")
	add_child(main)
	flock.set_style(1)
func _process(_d):
	f += 1
	if f % 900 == 0:
		var bins := PackedInt32Array(); bins.resize(12)
		var sx := 0.0; var sy := 0.0
		var hues: PackedVector2Array = flock._sim.get_hues()
		for h in hues:
			bins[int((h.angle() + PI) / TAU * 12.0) % 12] += 1
			sx += h.x; sy += h.y
		var r: float = Vector2(sx, sy).length() / hues.size()
		print("HUES t=%ds R=%.2f bins=%s" % [f / 60, r, bins])
	if f >= 3600: get_tree().quit()
