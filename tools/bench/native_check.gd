extends Node
## The native BoidSim must behave like the GDScript Flock. Starts both from the same
## state and compares them step by step, and checks native threaded vs single-thread.
## Run: godot --headless --path . res://tools/bench/native_check.tscn   (needs native/ built)

const VALS := {"cohesion": 2.0, "separation": 3.0, "alignment": 3.0, "target_force": 2.0, "view_distance": 80.0, "avoid_distance": 15.0, "min_speed": 90.0, "max_speed": 100.0, "max_flock_size": 25}

func make_flock(native: bool, threaded := true, extra := {}) -> Node2D:
	var fl = load("res://Actors/Flock/Flock.gd").new()
	fl.use_native = native
	fl.threaded = threaded
	for k in extra: fl.set(k, extra[k])
	$VP.add_child(fl)
	return fl

func _ready():
	if not ClassDB.class_exists(&"BoidSim"):
		print("NATIVE CHECK skipped: BoidSim extension not loaded (build native/ first)")
		get_tree().quit(); return
	var vp := SubViewport.new(); vp.name = "VP"; vp.size = Vector2i(1920, 1080); add_child(vp)
	await get_tree().process_frame
	var ok := true
	for cfg in [{"name": "default", "cap": 25, "rand": false, "targets": false},
			{"name": "cap 5", "cap": 5, "rand": false, "targets": false},
			{"name": "cap 300 (rarely hit)", "cap": 300, "rand": false, "targets": false},
			{"name": "random sampling, cap 8", "cap": 8, "rand": true, "targets": false},
			{"name": "flag targets", "cap": 25, "rand": false, "targets": true}]:
		var vals := VALS.duplicate(); vals["max_flock_size"] = cfg.cap
		var gd = make_flock(false); var nat = make_flock(true)
		await get_tree().process_frame
		gd.random_sampling = cfg.rand; nat.random_sampling = cfg.rand
		seed(5)
		gd.spawn(3000, vals)
		nat.spawn(3000, vals)
		# give the native one the GDScript flock's exact starting state
		var pos := PackedVector2Array(); var vel := PackedVector2Array()
		for i in 3000:
			pos.append(Vector2(gd.px[i], gd.py[i])); vel.append(Vector2(gd.vx[i], gd.vy[i]))
		nat._sim.set_state(pos, vel)
		if cfg.targets:
			for f in [gd, nat]:
				f.add_target(Vector2(300, 300)); f.add_target(Vector2(1500, 800))
		var worst_pos := 0.0; var worst_vel := 0.0; var fs_bad := 0
		var steps_checked := 0
		for step in 6:
			gd.step(0.016); nat.step(0.016)
			var np: PackedVector2Array = nat._sim.get_positions()
			var nv: PackedVector2Array = nat._sim.get_velocities()
			var nf: PackedInt32Array = nat._sim.get_flock_sizes()
			for i in 3000:
				worst_pos = maxf(worst_pos, np[i].distance_to(Vector2(gd.px[i], gd.py[i])))
				worst_vel = maxf(worst_vel, nv[i].distance_to(Vector2(gd.vx[i], gd.vy[i])))
				if nf[i] != gd.flock_size[i]: fs_bad += 1
			steps_checked += 1
		# float32 vs double rounding can flip a borderline neighbour or the cap choice; a handful is fine
		var pass_ := worst_pos < 0.5 and fs_bad <= 3000 * 6 / 500
		if not (worst_pos < 0.5): pass_ = false
		print("NATIVE CHECK [%s] 6 steps: max pos diff=%.5f  max vel diff=%.5f  flock_size mismatches=%d/%d  %s" % [cfg.name, worst_pos, worst_vel, fs_bad, 3000 * 6, "ok" if pass_ else "FAIL"])
		ok = ok and pass_
		gd.queue_free(); nat.queue_free()
		await get_tree().process_frame

	# native: threaded vs single thread must be bit-identical
	for rand in [false, true]:
		var a = make_flock(true, true, {"random_sampling": rand, "style": 1}); var b = make_flock(true, false, {"random_sampling": rand, "style": 1})
		await get_tree().process_frame
		seed(9); a.spawn(4000, VALS)
		var pos := PackedVector2Array(); var vel := PackedVector2Array()
		var p0: PackedVector2Array = a._sim.get_positions(); var v0: PackedVector2Array = a._sim.get_velocities()
		b.spawn(4000, VALS); b._sim.set_state(p0, v0)
		a._sim.set_state(p0, v0)
		for f in 300:
			a.step(0.016); b.step(0.016)
		var pa: PackedVector2Array = a._sim.get_positions(); var pb: PackedVector2Array = b._sim.get_positions()
		var va: PackedVector2Array = a._sim.get_velocities(); var vb: PackedVector2Array = b._sim.get_velocities()
		var d := 0.0
		for i in 4000: d = maxf(d, maxf(pa[i].distance_to(pb[i]), va[i].distance_to(vb[i])))
		var same_buf: bool = a._sim.get_body_buffer() == b._sim.get_body_buffer()
		print("NATIVE CHECK threaded vs single (random sampling=%s, neon) 300 steps: max diff=%s  render buffers identical=%s  %s" % [rand, str(d), same_buf, "ok" if d == 0.0 and same_buf else "FAIL"])
		ok = ok and d == 0.0 and same_buf
	print("NATIVE CHECK RESULT: ", "PASS" if ok else "FAIL")
	get_tree().quit()
