extends Node
## Looks for lattice structure in a settled flock:
##  - cell phase: boid positions modulo the grid cell, in a 6x6 histogram (uniform = no grid artifact;
##    the number printed is max/mean of the bins, 1.0 is perfectly even)
##  - nearest-neighbour distance histogram (a sharp peak means crystal-like spacing)
## usage: godot --path . --fixed-fps 60 --disable-vsync res://tools/bench/lattice.tscn -- [boids] [key=value flock settings...]
func _ready():
	var vp := SubViewport.new(); vp.size = Vector2i(1920, 1080); add_child(vp)
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	var fl = load("res://Actors/Flock/Flock.gd").new(); vp.add_child(fl)
	await get_tree().process_frame
	var vals := {"separation": 6.0, "avoid_distance": 20.0, "min_speed": 90.0, "max_speed": 100.0, "view_distance": 80.0}
	for a in args.slice(1):
		var kv = a.split("=")
		vals[kv[0]] = float(kv[1])
	seed(4); fl.spawn(int(args[0]) if args.size() > 0 else 6000, vals)
	for f in 1200: fl.step(0.016)
	var p: PackedVector2Array = fl._sim.get_positions()
	var cell: float = fl.grid_cell_size()
	var bins := PackedInt32Array(); bins.resize(36)
	for q in p:
		var fx := fposmod(q.x, cell) / cell; var fy := fposmod(q.y, cell) / cell
		bins[int(fx * 6) * 6 + int(fy * 6)] += 1
	var mean := float(p.size()) / 36.0
	var mx := 0
	for b in bins: mx = maxi(mx, b)
	# nearest neighbour distances via a coarse hash
	var grid := {}
	for i in p.size():
		var k := Vector2i(int(p[i].x / 12.0), int(p[i].y / 12.0))
		if not grid.has(k): grid[k] = []
		grid[k].append(i)
	var hist := PackedInt32Array(); hist.resize(12)
	var counted := 0
	for i in p.size():
		var k := Vector2i(int(p[i].x / 12.0), int(p[i].y / 12.0))
		var best := 1e9
		for dx in range(-2, 3):
			for dy in range(-2, 3):
				for j in grid.get(k + Vector2i(dx, dy), []):
					if j != i: best = minf(best, p[i].distance_to(p[j]))
		if best < 24.0:
			hist[int(best / 2.0)] += 1; counted += 1
	print("LATTICE cell=%.0fpx  cell-phase max/mean=%.2f   nearest-neighbour (2px bins up to 24): %s" % [cell, mx / mean, hist])
	get_tree().quit()
