extends Node
## Fast visual snapshots of the real scene, for tuning looks.
##
## Runs with a fixed timestep and no vsync, so several simulated seconds take a moment, and
## saves ONE png per variant (no per-frame capture). Many variants can be rendered in one process.
##
##   godot --path . --fixed-fps 60 --disable-vsync res://tools/snap/snap.tscn -- \
##       look=water boids=500 seconds=5 out=/tmp/water.png [seed=42] [flock.cohesion=3] [mat.surface.height_scale=12]
##
##   variants=a:key=val,key=val;b:key=val   renders each one to <out minus .png>_<name>.png
##
## Keys: look (crow|neon|water|droplets|fluid), boids, seconds, seed, out,
##   flock.<property>       sets a property on the Flock node (cohesion, max_flock_size, ...)
##   mat.<name>.<uniform>   sets a shader uniform on one of the look's materials (Flock.materials)
## tools/snap/sheet.py joins the results into one labelled contact sheet.

const SRGB_SHADER: Shader = preload("res://tools/snap/srgb.gdshader")
const LOOKS := {"crow": 0, "neon": 1, "water": 2, "droplets": 3, "fluid": 4}

func _ready() -> void:
	var base := {"look": "crow", "boids": "1000", "seconds": "4", "seed": "42", "out": "/tmp/snap.png"}
	var variants: Array = []
	for arg in OS.get_cmdline_user_args():
		var kv: PackedStringArray = arg.split("=", true, 1)
		if kv.size() != 2:
			continue
		if kv[0] == "variants":
			for v in kv[1].split(";", false):
				variants.append(v)
		else:
			base[kv[0]] = kv[1]
	if variants.is_empty():
		variants.append("")
	for variant in variants:
		var settings := base.duplicate()
		var name := ""
		if variant != "":
			var head: PackedStringArray = variant.split(":", true, 1)
			name = head[0]
			if head.size() > 1:
				for pair in head[1].split(",", false):
					var pv: PackedStringArray = pair.split("=", true, 1)
					if pv.size() == 2:
						settings[pv[0]] = pv[1]
		await _render(settings, name)
	get_tree().quit()


static func _parse(value: String) -> Variant:
	if value == "true": return true
	if value == "false": return false
	if value.is_valid_float(): return value.to_float()
	return value


func _render(settings: Dictionary, name: String) -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	seed(int(settings["seed"]))
	var main = load("res://Levels/RandomSpawn/RandomSpawn.tscn").instantiate()
	main.starting_boids = int(settings["boids"])
	viewport.add_child(main)
	var flock = main.get_node("Boids")
	flock.set_style(LOOKS[settings["look"]])
	for key in settings:
		var parts: PackedStringArray = String(key).split(".")
		if parts[0] == "flock" and parts.size() == 2:
			flock.set(parts[1], _parse(settings[key]))
		elif parts[0] == "mat" and parts.size() == 3:
			var material: ShaderMaterial = flock.materials.get(parts[1])
			if material == null:
				push_error("no material '%s' in this look (have %s)" % [parts[1], flock.materials.keys()])
			else:
				material.set_shader_parameter(parts[2], _parse(settings[key]))
	for i in int(float(settings["seconds"]) * 60.0):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var out: String = settings["out"]
	if name != "":
		out = out.trim_suffix(".png") + "_" + name + ".png"
	var image: Image
	if viewport.use_hdr_2d:
		# an HDR viewport holds linear light; the real window converts it to sRGB when displaying, so do the same
		var display := SubViewport.new()
		display.size = viewport.size
		display.render_target_update_mode = SubViewport.UPDATE_ONCE
		var rect := TextureRect.new()
		rect.texture = viewport.get_texture()
		var material := ShaderMaterial.new()
		material.shader = SRGB_SHADER
		rect.material = material
		display.add_child(rect)
		add_child(display)
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		image = display.get_texture().get_image()
		display.queue_free()
	else:
		image = viewport.get_texture().get_image()
	image.save_png(out)
	print("SNAP ", out)
	viewport.queue_free()
	await get_tree().process_frame
