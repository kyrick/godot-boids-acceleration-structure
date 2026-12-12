# Native simulation (optional)

`BoidSim` is the whole boid simulation in C++ as a GDExtension: the uniform grid, the
exact neighbour search, steering, the Neon colour mixing, and the MultiMesh buffers, on
its own thread pool. It is a port of `Actors/Flock/Flock.gd` + `Nodes/AccelStruct/AccelStructure.gd`
and is about 5x faster (10,000 boids: ~2 ms per frame instead of ~10 ms; 100,000 boids run at 55+ fps).

`Flock.gd` uses it automatically when the library is present and falls back to the GDScript
simulation when it is not (a fresh clone, another platform, or `use_native = false`).
The two behave the same: `tools/bench/native_check.gd` runs both from the same state and compares.

## Build (Linux x86_64)

You need `g++` and `scons` (for example `uv venv && uv pip install scons`).

```bash
# godot-cpp is not part of this repo; it is Godot's official C++ bindings
git clone --depth 1 https://github.com/godotengine/godot-cpp.git native/godot-cpp

cd native
scons -j"$(nproc)" platform=linux target=template_release arch=x86_64 api_version=4.8
```

That produces `native/bin/libboidsim.linux.template_release.x86_64.so`, which
`boidsim.gdextension` points at. Open the project in the editor once (or run
`godot --headless --path . --import`) so Godot registers the extension.

Other platforms: add a line for them to `boidsim.gdextension` and build with that
platform's `platform=` / `arch=`. The GDScript fallback works everywhere in the meantime.

Without a built library Godot logs "GDExtension dynamic library not found" at startup.
That is harmless: the game runs the GDScript simulation (`Flock.is_native()` is false).

## Files

- `src/boid_sim.{h,cpp}` - the simulation
- `src/thread_pool.h` - a small persistent thread pool
- `src/register_types.cpp` - extension entry point
- `SConstruct`, `boidsim.gdextension` - build and load configuration
