extends Node
## Times each stage of Flock.step() on a settled flock. Mirrors step(), so keep them in sync.
func _ready():
	var svp := SubViewport.new(); svp.size = Vector2i(1920, 1080); add_child(svp)
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = int(OS.get_cmdline_user_args()[0])
	main.get_node("Boids").use_native = false  # this times the GDScript simulation
	svp.add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main.set_process(false)
	var fl = main.get_node("Boids")
	for i in 300: fl.step(0.016)      # let flocks form
	var N := 100
	var t := {"move+cells (threaded)": 0.0, "bucket (serial)": 0.0, "steer (threaded, wall)": 0.0, "steer (1 thread)": 0.0, "publish": 0.0}
	var chunks: int = ceili(float(fl.count) / fl.CHUNK_SIZE)
	for it in N:
		var a := Time.get_ticks_usec()
		fl.accel.configure(fl.screen_size, fl.view_distance, fl.px, fl.py, fl.vx, fl.vy)
		fl._delta = 0.016
		fl._run(fl._move_chunk, chunks, true, "m")
		t["move+cells (threaded)"] += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec()
		fl.accel.bucket()
		t["bucket (serial)"] += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec()
		var task := WorkerThreadPool.add_group_task(fl._steer_chunk, chunks, -1, true, "x")
		WorkerThreadPool.wait_for_group_task_completion(task)
		t["steer (threaded, wall)"] += Time.get_ticks_usec() - a
		if it < 10:
			a = Time.get_ticks_usec()
			for c in chunks: fl._steer_chunk(c)
			t["steer (1 thread)"] += (Time.get_ticks_usec() - a) * 10.0
		a = Time.get_ticks_usec()
		fl._publish_visuals()
		t["publish"] += Time.get_ticks_usec() - a
		var sx: PackedFloat32Array = fl.vx; fl.vx = fl._next_vx; fl._next_vx = sx
		var sy: PackedFloat32Array = fl.vy; fl.vy = fl._next_vy; fl._next_vy = sy
	var s := "PHASES boids=%d (ms/frame)" % fl.count
	for k in t: s += "  %s=%.2f" % [k, t[k] / N / 1000.0]
	print(s)
	get_tree().quit()
