extends Node
# usage: godot --path . res://tools/bench/bench.tscn -- <boids> [neon|water|droplets|fluid] [gdscript]
var main
var frames: Array[float] = []
var proc: Array[float] = []
var f := 0
const WARMUP := 120
const SAMPLES := 400
func _ready():
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var w := get_window()
	w.content_scale_size = Vector2i(1920, 1080)
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	await get_tree().process_frame
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	if args.size() > 0: main.starting_boids = int(args[0])
	if args.size() > 1 and args[1] == "neon":
		main.get_node("Boids").style = 1
	elif args.size() > 1 and ["water", "droplets", "fluid"].has(args[1]):
		main.get_node("Boids").style = ["water", "droplets", "fluid"].find(args[1]) + 2
	if args.has("gdscript"):
		main.get_node("Boids").use_native = false
	add_child(main)
func _process(d):
	if main == null: return
	f += 1
	if f > WARMUP:
		frames.append(d * 1000.0)
		proc.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	if f == WARMUP + SAMPLES:
		var sorted := frames.duplicate(); sorted.sort()
		var avg := 0.0
		for x in frames: avg += x
		avg /= frames.size()
		var pavg := 0.0
		for x in proc: pavg += x
		pavg /= proc.size()
		print("BENCH boids=%d  frame_avg=%.2fms (%.0f fps)  p95=%.2fms  max=%.2fms  script_process_avg=%.2fms  objects=%d" % [main.starting_boids, avg, 1000.0/avg, sorted[int(sorted.size()*0.95)], sorted[-1], pavg, Performance.get_monitor(Performance.OBJECT_COUNT)])
		get_tree().quit()
