extends Node
## Add `-- random` to check the random neighbour sampling mode too.
func _ready():
	var random := OS.get_cmdline_user_args().has("random")
	var svp := SubViewport.new(); svp.size = Vector2i(1920, 1080); add_child(svp)
	var vals := {"cohesion": 2.0, "separation": 3.0, "alignment": 3.0, "target_force": 2.0, "view_distance": 80.0, "avoid_distance": 15.0, "min_speed": 90.0, "max_speed": 100.0, "max_flock_size": 25}
	var flocks := []
	for th in [true, false]:
		var fl = load("res://Actors/Flock/Flock.gd").new()
		fl.threaded = th
		fl.use_native = false  # this checks the GDScript simulation; native_check.gd covers the native one
		fl.random_sampling = random
		svp.add_child(fl)
		seed(123)
		fl.spawn(2000, vals)
		flocks.append(fl)
	await get_tree().process_frame
	for f in 300:
		for fl in flocks: fl.step(0.016)
	var a = flocks[0]; var b = flocks[1]
	var max_pos := 0.0; var max_vel := 0.0; var fs_diff := 0
	for i in a.count:
		max_pos = maxf(max_pos, maxf(absf(a.px[i] - b.px[i]), absf(a.py[i] - b.py[i])))
		max_vel = maxf(max_vel, maxf(absf(a.vx[i] - b.vx[i]), absf(a.vy[i] - b.vy[i])))
		if a.flock_size[i] != b.flock_size[i]: fs_diff += 1
	var moved := 0.0
	for i in 200: moved += Vector2(a.vx[i], a.vy[i]).length()
	print("DETERMINISM%s 2000 boids x 300 frames, threaded vs single-thread: max position diff=%s  max velocity diff=%s  flock_size mismatches=%d  (avg speed of first 200 boids=%.1f, so they really moved)" % [" (random sampling)" if random else "", str(max_pos), str(max_vel), fs_diff, moved / 200.0])
	get_tree().quit()
