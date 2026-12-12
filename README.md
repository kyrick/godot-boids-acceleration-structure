# Boids in Godot with Acceleration Structure

This is my second attempt at boids in godot. It uses an acceleration structure (a spatial partitioning scheme) to optimize the nearest neighbor lookups. All boid positions are bucketed into a uniform 2D grid whose cells are half the view distance wide. Each boid only looks at the cells around it that can contain a neighbor, then keeps the ones inside its view range, instead of looping over every other boid.

The boids are plain data, not nodes, and the whole simulation runs in a compiled C++ extension (`native/`, a GDExtension) on its own thread pool, with the results drawn in batched MultiMesh draws. 10,000 boids take about 2 ms a frame and 100,000 run at 150+ fps. **Build it once after cloning** (see `native/README.md`); the game needs it. The original pure-GDScript version is archived in `legacy/`.

For more information on boids see [Craig Reynolds Boids](https://en.wikipedia.org/wiki/Boids). A more detailed breakdown of [Boids with pseudocode can be found here](http://www.kfish.org/boids/pseudocode.html).

![screenshot](screenshot.png)

# Running the Demo

Click F5 to run the default scene

The side panel has sliders for every flocking setting, the number of boids, the look (Crow, Neon, Water, Droplets, Fluid), and toggles for the grid and glow. Click a value box to type an exact number.

Controls: 
* left click - place a target flag
* right click - clear flags
* space - show/hide the panel
* escape - exit
* G - toggle visible grid
* V - toggle glow effect
* R - respawn boids
* Q - reset simulation (factory reset the boids)

# Benchmarks and checks

`tools/bench` has frame time and profiling scenes, plus checks that the threaded simulation matches the single threaded result, and measurements of smoothness, wall hugging and colour variety. `tools/snap` renders fast snapshots of any look for tuning. See the README there.

# Credits

- The original controls and glow effect came from [RKelln's fork of this repo](https://github.com/RKelln/godot-boids-acceleration-structure/tree/jackson). They added a lot of amazing special effects! Check it out it's very cool!
- This project uses the [FarmPuzzleAnimals](https://comigo.itch.io/farm-puzzle-animals) pack created by [CoMiGo](https://comigo.itch.io/)  
