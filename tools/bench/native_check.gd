extends Node
## Correctness checks for the native BoidSim (needs native/ built):
##  - threaded and single-thread runs are bit-identical (positions, velocities, render buffers),
##    with and without random neighbour sampling, in a few looks
##  - sanity: speeds stay within [min_speed, max_speed], nothing is NaN, and boids stay on screen
## Run: godot --headless --path . res://tools/bench/native_check.tscn

const VALS := {"cohesion": 2.0, "separation": 6.0, "alignment": 3.0, "target_force": 2.0, "view_distance": 80.0,
		"avoid_distance": 20.0, "min_speed": 90.0, "max_speed": 100.0, "max_flock_size": 15}
const N := 4000

func make_flock(threaded: bool, extra: Dictionary) -> Node2D:
	var fl = load("res://Actors/Flock/Flock.gd").new()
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

	for cfg in [{"rand": false, "style": 1}, {"rand": true, "style": 1}, {"rand": true, "style": 3}, {"rand": true, "style": 2}]:
		var extra := {"random_sampling": cfg.rand, "style": cfg.style}
		var a = make_flock(true, extra); var b = make_flock(false, extra)
		await get_tree().process_frame
		seed(9); a.spawn(N, VALS)
		var p0: PackedVector2Array = a._sim.get_positions(); var v0: PackedVector2Array = a._sim.get_velocities()
		b.spawn(N, VALS); b._sim.set_state(p0, v0)
		a._sim.set_state(p0, v0)
		for f in 300:
			a.step(0.016); b.step(0.016)
		var pa: PackedVector2Array = a._sim.get_positions(); var pb: PackedVector2Array = b._sim.get_positions()
		var va: PackedVector2Array = a._sim.get_velocities(); var vb: PackedVector2Array = b._sim.get_velocities()
		var d := 0.0
		var min_s := 1e9; var max_s := 0.0; var off := 0; var bad := 0
		for i in N:
			d = maxf(d, maxf(pa[i].distance_to(pb[i]), va[i].distance_to(vb[i])))
			var sp := va[i].length()
			min_s = minf(min_s, sp); max_s = maxf(max_s, sp)
			if is_nan(pa[i].x) or is_nan(sp): bad += 1
			if pa[i].x < -5 or pa[i].y < -5 or pa[i].x > 1925 or pa[i].y > 1085: off += 1
		var same_buf: bool = a._sim.get_body_buffer() == b._sim.get_body_buffer()
		var sane := bad == 0 and off == 0 and min_s > 89.0 and max_s < 100.01
		var pass_ := d == 0.0 and same_buf and sane
		print("NATIVE CHECK [look %d, random=%s] 300 steps: threaded vs single diff=%s buffers identical=%s | speed %.1f..%.1f, off-screen=%d, NaN=%d  %s" % [
				cfg.style, cfg.rand, str(d), same_buf, min_s, max_s, off, bad, "ok" if pass_ else "FAIL"])
		ok = ok and pass_
		a.queue_free(); b.queue_free()
		await get_tree().process_frame
	print("NATIVE CHECK RESULT: ", "PASS" if ok else "FAIL")
	get_tree().quit()
