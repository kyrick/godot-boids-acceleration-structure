extends SceneTree
# Ground truth = the ORIGINAL get_flock_status() with every boid in one big "cell" (pure brute force).
const NewAccel = preload("res://Nodes/AccelStruct/AccelStructure.gd")
const ReferenceBoid = preload("res://tools/bench/reference_boid.gd")

func _init():
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var ok := true
	# n, view, avoid, cap   (view 5 exercises the minimum-cell floor; huge cap = uncapped)
	for cfg in [[1500, 80.0, 15.0, 100000], [3000, 40.0, 20.0, 100000], [800, 100.0, 15.0, 100000], [1200, 5.0, 2.0, 100000], [1000, 300.0, 15.0, 100000], [1500, 80.0, 15.0, 15], [1500, 80.0, 15.0, 5]]:
		ok = run(rng, cfg[0], cfg[1], cfg[2], cfg[3]) and ok
	print("EXACT RESULT: ", "PASS" if ok else "FAIL")
	quit()

func run(rng: RandomNumberGenerator, n: int, view: float, avoid: float, cap: int) -> bool:
	var screen := Vector2(1920, 1080)
	var centers := []
	for c in 12: centers.append(Vector2(rng.randf_range(0, 1920), rng.randf_range(0, 1080)))
	var olds := []
	for i in n:
		var p: Vector2
		var r := rng.randf()
		if r < 0.6: p = centers[rng.randi() % 12] + Vector2(rng.randfn(0, 60), rng.randfn(0, 60))
		elif r < 0.9: p = Vector2(rng.randf_range(0, 1920), rng.randf_range(0, 1080))
		else: p = Vector2(rng.randf_range(-50, 1970), rng.randf_range(-50, 1130))   # off-screen / edge
		var b := Node2D.new()
		b.set_script(ReferenceBoid)
		root.add_child(b)
		b.position = p
		b.velocity = Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(80, 100)
		b.view_distance = view; b.avoid_distance = avoid; b.max_flock_size = 100000
		olds.append(b)
	for b in olds: b.flock = [olds]          # brute force: everyone is a candidate

	var px := PackedFloat32Array(); var py := PackedFloat32Array(); var vx := PackedFloat32Array(); var vy := PackedFloat32Array()
	for b in olds:
		px.append(b.position.x); py.append(b.position.y); vx.append(b.velocity.x); vy.append(b.velocity.y)
	var acc = NewAccel.new()
	acc.configure(screen, view, px, py, vx, vy)
	acc.rebuild()

	var out := PackedFloat32Array(); out.resize(6)
	var ranges := PackedInt32Array(); ranges.resize(64)
	var mism := 0; var cap_bad := 0; var max_diff := 0.0; var nb_total := 0
	for i in n:
		var truth: Array = olds[i].get_flock_status()
		var got_n: int = acc.query(i, view, avoid, cap, out, ranges)
		var got := [Vector2(out[0], out[1]), Vector2(out[2], out[3]), Vector2(out[4], out[5])]
		nb_total += truth[3]
		if cap >= 100000:
			if truth[3] != got_n: mism += 1
			for k in 3: max_diff = max(max_diff, (truth[k] - got[k]).length())
		else:
			if got_n != mini(truth[3], cap): cap_bad += 1
	var good: bool = (mism == 0 and max_diff < 1e-3 and cap_bad == 0)
	print("EXACT n=%d view=%.0f cap=%s cell=%.0f: avg_true_neighbours=%.1f  count_mismatches=%d  cap_violations=%d  max_vector_diff=%s  %s" % [n, view, "off" if cap >= 100000 else str(cap), acc.cell_size, float(nb_total)/n, mism, cap_bad, str(max_diff), "ok" if good else "MISMATCH"])
	for b in olds: b.queue_free()
	return good
