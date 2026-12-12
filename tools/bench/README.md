# Benchmarks and correctness checks

Run from the project root (`godot` = the 4.8 binary).

| What | Command |
|---|---|
| Frame time of the real scene (vsync off, 1920x1080), N boids. Add a look: `neon`, `water`, `droplets`, `fluid` | `godot --path . res://tools/bench/bench.tscn -- 3000` |
| Native simulation: threaded and single-thread runs are bit-identical, speeds stay in range, nothing leaves the screen (4 looks). Needs `native/` built | `godot --headless --path . res://tools/bench/native_check.tscn` |
| How jerky the heading changes are (mean / 99th percentile / max turn per frame) for a smoothing value | `godot --path . res://tools/bench/smooth.tscn -- 0.92` |
| How much the flock hugs the screen edges | `godot --path . res://tools/bench/walls.tscn` |
| Whether the colour variety survives (hue histogram over a minute) | `godot --path . --fixed-fps 60 --disable-vsync res://tools/bench/hues.tscn -- 3000` |

The GDScript-era checks (grid exactness against a brute-force oracle, phase timings) live in
`legacy/gdscript_sim/bench/` with the old simulation.

Numbers are for this machine (20 cores, RTX 3080); compare before/after on the
same machine rather than against these.
