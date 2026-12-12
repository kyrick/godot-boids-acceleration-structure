# Benchmarks and correctness checks

Run from the project root (`godot` = the 4.8 binary).

| What | Command |
|---|---|
| Frame time of the real scene (vsync off, 1920x1080), N boids. Add `neon` for the other look and `gdscript` to force the GDScript simulation (the native one is used when built) | `godot --path . res://tools/bench/bench.tscn -- 3000` |
| Native (C++) simulation behaves like the GDScript one, and its threaded/single-thread runs match. Needs `native/` built | `godot --headless --path . res://tools/bench/native_check.tscn` |
| Where the time goes in `step()`: move, grid bucketing, steering (threaded and single thread), publish | `godot --path . res://tools/bench/phases.tscn -- 3000` |
| Grid finds exactly the boids a brute-force search would (7 configs, incl. off-screen boids and the flock-size cap) | `godot --headless --path . -s res://tools/bench/exact.gd` |
| Threaded and single-thread runs give bit-identical results | `godot --headless --path . res://tools/bench/determinism.tscn` (add `-- random` for random neighbour sampling) |

`reference_boid.gd` is the original (Godot 3 era) `get_flock_status()`, kept
as the oracle for `exact.gd`: it is run with every boid in one big cell, which
makes it a brute-force search using the original flocking formulas.

Numbers are for this machine (20 cores, RTX 3080); compare before/after on the
same machine rather than against these.
