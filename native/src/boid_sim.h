#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <cstdint>
#include <vector>

namespace godot {

// The whole boid simulation in C++: uniform grid, exact neighbour search, steering,
// the Neon colour mixing, and the MultiMesh instance buffers. It is a port of
// Flock.gd + AccelStructure.gd (the GDScript versions stay as the fallback and as
// the reference the tests compare against).
class BoidSim : public RefCounted {
	GDCLASS(BoidSim, RefCounted)

public:
	enum Look { LOOK_CROW = 0, LOOK_NEON = 1, LOOK_WATER = 2, LOOK_DROPLETS = 3, LOOK_FLUID = 4 };

	void spawn(int64_t n, Vector2 screen, int64_t seed);
	void set_params(double max_speed, double min_speed, double target_force, double cohesion, double alignment,
			double separation, double view_distance, double avoid_distance, int64_t max_flock_size,
			bool stay_on_screen, bool random_sampling, bool threaded, double smoothing);
	void set_look(int64_t look, bool glow_on, double blob_size);
	void set_targets(const PackedVector2Array &targets);
	void step(double delta);
	void refresh_visuals();

	PackedFloat32Array get_body_buffer() const;
	PackedFloat32Array get_glow_buffer() const;
	int64_t get_count() const { return count; }
	double get_grid_cell_size() const { return cell_size; }
	Vector2 get_grid_size() const { return Vector2(sx, sy); }

	// state access for tests and tools
	void set_state(const PackedVector2Array &pos, const PackedVector2Array &vel);
	PackedVector2Array get_positions() const;
	PackedVector2Array get_velocities() const;
	PackedInt32Array get_flock_sizes() const;
	PackedVector2Array get_hues() const; // each boid's colour as (cos, sin) of its angle on the colour wheel

protected:
	static void _bind_methods();

private:
	static constexpr int CHUNK = 64;
	static constexpr int PARALLEL_MOVE_MIN = 2000;
	static constexpr int BODY_STRIDE = 12;
	static constexpr float MIN_CELL = 16.0f;
	static constexpr float SCREEN_AVOID_FORCE = 10.0f; // push at the very edge; ramps up across WALL_MARGIN
	static constexpr int SEP_CAP = 32;  // most close boids counted for separation (random-sampling mode) ...
	static constexpr int SEP_LOOK = 400; // ... and most candidates examined while looking for them
	static constexpr float WALL_MARGIN = 110.0f;
	static constexpr float ARROW_OFFSET = 1.61354f;
	static constexpr float ARROW_SCALE = 0.4f;
	static constexpr float CROW_GLOW_SCALE = 0.15f;
	static constexpr float NEON_TAIL_BASE = 10.0f;
	static constexpr float NEON_TAIL_PER_SPEED = 0.22f;
	static constexpr float NEON_WIDTH = 7.0f;
	static constexpr float NEON_HALO_SIZE = 44.0f;
	static constexpr float COMET_W = 64.0f, COMET_H = 16.0f, HALO_TEX = 64.0f;
	static constexpr float WAKE_SIZE = 18.0f;
	static constexpr float WAKE_AMP = 0.0036f;
	static constexpr float COLOUR_MIX_RATE = 4.0f;
	static constexpr float COLOUR_SOURCE_RATE = 1.0f;
	static constexpr float COLOUR_JITTER = 0.03f;
	static constexpr float COLOUR_LONER_JITTER = 0.18f;
	static constexpr int COLOUR_LONER_COUNT = 3;
	static constexpr int PALETTE_HUES = 64;
	static constexpr int PALETTE_CROWD = 32;

	struct Neighbours {
		float coh_x, coh_y, ali_x, ali_y, sep_x, sep_y;
		int n;
	};

	// parameters
	float smoothing = 0.0f;
	float max_speed = 100, min_speed = 80, target_force = 2, cohesion = 2, alignment = 3, separation = 5;
	float view_distance = 50, avoid_distance = 15;
	int max_flock = 15;
	bool stay_on_screen = true, random_sampling = false, threaded = true;
	int look = LOOK_CROW;
	bool glow_on = true;
	float blob_size = 16.0f;
	std::vector<Vector2> targets;

	// boids
	int count = 0;
	Vector2 screen;
	std::vector<float> px, py, vx, vy, nvx, nvy, sax, say, highlight, hue_x, hue_y;
	std::vector<int> flock_size;
	float delta = 0;
	int frame = 0;
	float colour_time = 0.0f; // seconds, drives the drifting colour field

	// grid
	float cell_size = 40;
	int sx = 0, sy = 0, rows = 1;
	std::vector<int> cell_x, cell_y, cell_of, cell_start, items;
	std::vector<float> cell_hue_x, cell_hue_y;

	// drawing
	std::vector<float> body, glow;
	std::vector<float> palette; // PALETTE_HUES * PALETTE_CROWD * 3

	bool uses_hue() const { return look == LOOK_NEON || look == LOOK_DROPLETS || look == LOOK_FLUID; }
	void build_palette();
	void configure_grid();
	void move_chunk(int chunk);
	void bucket();
	void sum_hues_by_cell();
	void steer_chunk(int chunk);
	void draw_range(int first, int last);
	template <bool SHUFFLE>
	void query(int i, int shuffle, Neighbours &out) const;
	void neighbourhood_hues(int i, float &a, float &b, int &n) const;
	void run(int chunks, bool parallel, void (BoidSim::*fn)(int));

public:
	BoidSim();
};

} // namespace godot
