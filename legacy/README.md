# Legacy: the GDScript simulation

The original pure-GDScript boids simulation, frozen when the project moved fully to the
compiled `BoidSim` backend (`native/`). Nothing here is loaded by the game (`.gdignore`
hides this folder from Godot), it is not maintained, and the paths inside it point at the
old layout, so it will not run as-is. It is kept as a readable reference for the algorithm
and for the oracle tests.

- `gdscript_sim/Flock.gd`: the old `Actors/Flock/Flock.gd`, simulation and drawing together.
- `gdscript_sim/AccelStructure.gd`: the uniform grid (counting sort, ring-by-ring neighbour search).
- `gdscript_sim/bench/`: `reference_boid.gd` (the original Godot 3 flocking formulas, a brute-force
  oracle), `exact.gd`, `determinism.gd`, `phases.gd`.

The old separation and minimum-speed rules differ slightly from the native ones; see git history.
