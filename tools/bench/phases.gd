extends Node
func _ready():
	var svp := SubViewport.new(); svp.size = Vector2i(1920, 1080); add_child(svp)
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = int(OS.get_cmdline_user_args()[0])
	svp.add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main.set_process(false)
	var fl = main.get_node("Boids")
	for i in 300: fl.step(0.016)      # let flocks form
	var N := 100
	var t_step := 0.0; var t_vis := 0.0; var t_reb := 0.0; var t_q := 0.0
	for i in N:
		var a := Time.get_ticks_usec(); fl.step(0.016); t_step += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec(); fl._update_visuals(); t_vis += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec(); fl.accel.configure(fl.screen_size, fl.view_distance, fl.px, fl.py, fl.vx, fl.vy); fl.accel.rebuild(); t_reb += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec()
		for k in fl.count: fl.accel.query(k, fl.view_distance, fl.avoid_distance, fl.max_flock_size)
		t_q += Time.get_ticks_usec() - a
	print("PHASES boids=%d  step(total incl. visuals)=%.2fms  visuals=%.2fms  grid rebuild=%.2fms  neighbour queries=%.2fms  => steering etc=%.2fms" % [fl.count, t_step/N/1000.0, t_vis/N/1000.0, t_reb/N/1000.0, t_q/N/1000.0, (t_step - t_vis - t_reb - t_q)/N/1000.0])
	get_tree().quit()
