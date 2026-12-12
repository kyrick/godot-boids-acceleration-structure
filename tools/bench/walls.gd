extends Node
## Measures how much the flock hugs the screen edges: share of boids within 40 px of a wall,
## compared with the share of the screen that band covers. usage: ... walls.tscn
var flock
var f := 0
var hug := 0.0
var n := 0
var para := 0.0
var para_n := 0
func _ready():
	seed(3)
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = 2000
	add_child(main)
	flock = main.get_node("Boids")
func _process(_d):
	f += 1
	if f > 300 and f % 10 == 0:
		var p: PackedVector2Array = flock._sim.get_positions()
		var s: Vector2 = flock.screen_size
		var near := 0
		var v: PackedVector2Array = flock._sim.get_velocities()
		for k in p.size():
			var q := p[k]
			if q.x < 40 or q.y < 40 or q.x > s.x - 40 or q.y > s.y - 40: near += 1
			# within 70 px of exactly one edge: how much of the velocity runs along the wall?
			var dl := minf(q.x, s.x - q.x)
			var dv := minf(q.y, s.y - q.y)
			if dl < 70 and dv > 70:
				para += absf(v[k].y) / v[k].length(); para_n += 1
			elif dv < 70 and dl > 70:
				para += absf(v[k].x) / v[k].length(); para_n += 1
		hug += float(near) / p.size(); n += 1
	if f == 1500:
		var s: Vector2 = flock.screen_size
		var band := 1.0 - (s.x - 80) * (s.y - 80) / (s.x * s.y)
		print("WALLS along-wall share of velocity near edges: %.2f (0.64 = random heading)" % (para / maxf(para_n, 1)))
		print("WALLS boids within 40px of an edge: %.1f%% (uniform would be %.1f%%)" % [hug / n * 100.0, band * 100.0])
		get_tree().quit()
