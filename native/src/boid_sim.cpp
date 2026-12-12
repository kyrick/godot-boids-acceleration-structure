#include "boid_sim.h"
#include "thread_pool.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <random>

using namespace godot;

static ThreadPool &pool() {
	static ThreadPool p;
	return p;
}

BoidSim::BoidSim() {
	build_palette();
}

void BoidSim::_bind_methods() {
	ClassDB::bind_method(D_METHOD("spawn", "n", "screen", "seed"), &BoidSim::spawn);
	ClassDB::bind_method(D_METHOD("set_params", "max_speed", "min_speed", "target_force", "cohesion", "alignment", "separation", "view_distance", "avoid_distance", "max_flock_size", "stay_on_screen", "random_sampling", "threaded", "smoothing"), &BoidSim::set_params, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("set_look", "look", "glow_on", "blob_size"), &BoidSim::set_look, DEFVAL(16.0));
	ClassDB::bind_method(D_METHOD("set_targets", "targets"), &BoidSim::set_targets);
	ClassDB::bind_method(D_METHOD("step", "delta"), &BoidSim::step);
	ClassDB::bind_method(D_METHOD("refresh_visuals"), &BoidSim::refresh_visuals);
	ClassDB::bind_method(D_METHOD("get_body_buffer"), &BoidSim::get_body_buffer);
	ClassDB::bind_method(D_METHOD("get_glow_buffer"), &BoidSim::get_glow_buffer);
	ClassDB::bind_method(D_METHOD("get_count"), &BoidSim::get_count);
	ClassDB::bind_method(D_METHOD("get_grid_cell_size"), &BoidSim::get_grid_cell_size);
	ClassDB::bind_method(D_METHOD("get_grid_size"), &BoidSim::get_grid_size);
	ClassDB::bind_method(D_METHOD("set_state", "positions", "velocities"), &BoidSim::set_state);
	ClassDB::bind_method(D_METHOD("get_positions"), &BoidSim::get_positions);
	ClassDB::bind_method(D_METHOD("get_velocities"), &BoidSim::get_velocities);
	ClassDB::bind_method(D_METHOD("get_flock_sizes"), &BoidSim::get_flock_sizes);
	ClassDB::bind_method(D_METHOD("get_hues"), &BoidSim::get_hues);
}

// ---------------------------------------------------------------- setup

void BoidSim::spawn(int64_t n, Vector2 p_screen, int64_t seed) {
	count = (int)n;
	screen = p_screen;
	std::mt19937_64 rng((uint64_t)seed);
	std::uniform_real_distribution<float> u01(0.0f, 1.0f);
	for (auto *v : { &px, &py, &vx, &vy, &nvx, &nvy, &sax, &say, &highlight, &hue_x, &hue_y }) {
		v->assign(count, 0.0f);
	}
	flock_size.assign(count, 0);
	for (int i = 0; i < count; i++) {
		px[i] = u01(rng) * screen.x;
		py[i] = u01(rng) * screen.y;
		float dx, dy, len;
		do {
			dx = u01(rng) * 2 - 1;
			dy = u01(rng) * 2 - 1;
			len = std::sqrt(dx * dx + dy * dy);
		} while (len < 1e-4f);
		vx[i] = dx / len * max_speed;
		vy[i] = dy / len * max_speed;
		float a = u01(rng) * 6.2831853f;
		hue_x[i] = std::cos(a);
		hue_y[i] = std::sin(a);
	}
	body.assign((size_t)count * BODY_STRIDE, 0.0f);
	glow.assign((size_t)count * BODY_STRIDE, 0.0f);
	frame = 0;
	configure_grid();
	refresh_visuals();
}

void BoidSim::set_params(double p_max_speed, double p_min_speed, double p_target_force, double p_cohesion, double p_alignment,
		double p_separation, double p_view_distance, double p_avoid_distance, int64_t p_max_flock_size,
		bool p_stay_on_screen, bool p_random_sampling, bool p_threaded, double p_smoothing) {
	smoothing = (float)p_smoothing;
	max_speed = p_max_speed;
	min_speed = p_min_speed;
	target_force = p_target_force;
	cohesion = p_cohesion;
	alignment = p_alignment;
	separation = p_separation;
	view_distance = p_view_distance;
	avoid_distance = p_avoid_distance;
	max_flock = (int)std::max<int64_t>(p_max_flock_size, 1);
	stay_on_screen = p_stay_on_screen;
	random_sampling = p_random_sampling;
	threaded = p_threaded;
}

void BoidSim::set_look(int64_t p_look, bool p_glow_on, double p_blob_size) {
	look = (int)p_look;
	glow_on = p_glow_on;
	blob_size = (float)p_blob_size;
}

void BoidSim::set_targets(const PackedVector2Array &p_targets) {
	targets.assign(p_targets.ptr(), p_targets.ptr() + p_targets.size());
}

void BoidSim::set_state(const PackedVector2Array &pos, const PackedVector2Array &vel) {
	int n = (int)std::min(pos.size(), vel.size());
	if (n != count) {
		count = n;
		for (auto *v : { &px, &py, &vx, &vy, &nvx, &nvy, &sax, &say, &highlight, &hue_x, &hue_y }) {
			v->assign(count, 0.0f);
		}
		flock_size.assign(count, 0);
		body.assign((size_t)count * BODY_STRIDE, 0.0f);
		glow.assign((size_t)count * BODY_STRIDE, 0.0f);
	}
	for (int i = 0; i < count; i++) {
		px[i] = pos[i].x;
		py[i] = pos[i].y;
		vx[i] = vel[i].x;
		vy[i] = vel[i].y;
		hue_x[i] = std::cos(i * 0.7f); // deterministic colours, so two sims can be compared
		hue_y[i] = std::sin(i * 0.7f);
	}
}

PackedVector2Array BoidSim::get_positions() const {
	PackedVector2Array a;
	a.resize(count);
	for (int i = 0; i < count; i++) a.set(i, Vector2(px[i], py[i]));
	return a;
}

PackedVector2Array BoidSim::get_velocities() const {
	PackedVector2Array a;
	a.resize(count);
	for (int i = 0; i < count; i++) a.set(i, Vector2(vx[i], vy[i]));
	return a;
}

PackedVector2Array BoidSim::get_hues() const {
	PackedVector2Array out;
	out.resize(count);
	for (int i = 0; i < count; i++) out[i] = Vector2(hue_x[i], hue_y[i]);
	return out;
}

PackedInt32Array BoidSim::get_flock_sizes() const {
	PackedInt32Array a;
	a.resize(count);
	for (int i = 0; i < count; i++) a.set(i, flock_size[i]);
	return a;
}

static void hsv_to_rgb(float h, float s, float v, float &r, float &g, float &b) {
	float hh = (h - std::floor(h)) * 6.0f;
	int k = (int)hh;
	float f = hh - k;
	float p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
	switch (k % 6) {
		case 0: r = v; g = t; b = p; break;
		case 1: r = q; g = v; b = p; break;
		case 2: r = p; g = v; b = t; break;
		case 3: r = p; g = q; b = v; break;
		case 4: r = t; g = p; b = v; break;
		default: r = v; g = p; b = q; break;
	}
}

void BoidSim::build_palette() {
	palette.assign((size_t)PALETTE_HUES * PALETTE_CROWD * 3, 0.0f);
	for (int hd = 0; hd < PALETTE_HUES; hd++) {
		float hue = (hd + 0.5f) / PALETTE_HUES;
		for (int cs = 0; cs < PALETTE_CROWD; cs++) {
			float crowd = cs / float(PALETTE_CROWD - 1);
			float r, g, b;
			hsv_to_rgb(hue, 0.8f - 0.25f * crowd, 0.35f + 0.65f * crowd, r, g, b);
			float boost = 0.75f + 0.45f * crowd;
			float *p = &palette[((size_t)hd * PALETTE_CROWD + cs) * 3];
			p[0] = r * boost;
			p[1] = g * boost;
			p[2] = b * boost;
		}
	}
}

// ---------------------------------------------------------------- grid

void BoidSim::configure_grid() {
	cell_size = std::max(view_distance / 2.0f, MIN_CELL);
	sx = (int)std::floor(screen.x / cell_size);
	sy = (int)std::floor(screen.y / cell_size);
	rows = sy + 1;
	size_t cells = (size_t)(sx + 1) * rows;
	cell_start.assign(cells + 1, 0);
	if ((int)cell_x.size() != count) {
		cell_x.assign(count, 0);
		cell_y.assign(count, 0);
		cell_of.assign(count, 0);
		items.assign(count, 0);
	}
}

void BoidSim::bucket() {
	std::fill(cell_start.begin(), cell_start.end(), 0);
	for (int i = 0; i < count; i++) {
		cell_start[cell_of[i] + 1]++;
	}
	for (size_t c = 0; c + 1 < cell_start.size(); c++) {
		cell_start[c + 1] += cell_start[c];
	}
	std::vector<int> cursor(cell_start);
	for (int i = 0; i < count; i++) {
		items[cursor[cell_of[i]]++] = i;
	}
}

void BoidSim::sum_hues_by_cell() {
	size_t cells = cell_start.size() - 1;
	cell_hue_x.assign(cells, 0.0f);
	cell_hue_y.assign(cells, 0.0f);
	for (int i = 0; i < count; i++) {
		cell_hue_x[cell_of[i]] += hue_x[i];
		cell_hue_y[cell_of[i]] += hue_y[i];
	}
}

void BoidSim::neighbourhood_hues(int i, float &a, float &b, int &n) const {
	int cx = cell_x[i], cy = cell_y[i];
	int y0 = std::max(cy - 1, 0), y1 = std::min(cy + 1, sy);
	a = b = 0;
	n = 0;
	for (int gx = std::max(cx - 1, 0); gx <= std::min(cx + 1, sx); gx++) {
		int base = gx * rows;
		n += cell_start[base + y1 + 1] - cell_start[base + y0];
		for (int c = base + y0; c <= base + y1; c++) {
			a += cell_hue_x[c];
			b += cell_hue_y[c];
		}
	}
}

// ---------------------------------------------------------------- neighbour search

// Same search as AccelStructure.gd: ring by ring (nearest first), stop at the cap.
// With SHUFFLE the cells of a ring and the bodies of a cell start from a hashed point.
template <bool SHUFFLE>
void BoidSim::query(int i, int shuffle, Neighbours &out) const {
	const float *PX = px.data(), *PY = py.data(), *VX = vx.data(), *VY = vy.data();
	const int *start = cell_start.data();
	const int *it = items.data();
	const float x = PX[i], y = PY[i];
	const int cx = cell_x[i], cy = cell_y[i];
	const int reach = (int)std::ceil(view_distance / cell_size);
	const float view2 = view_distance * view_distance;
	const float avoid2 = avoid_distance * avoid_distance;
	int n = 0;
	float align_x = 0, align_y = 0, center_x = 0, center_y = 0, avoid_x = 0, avoid_y = 0;
	int ranges[128];

	if (!SHUFFLE) {
		for (int r = 0; r <= reach; r++) {
			int nr = 0;
			auto add = [&](int c) {
				if (start[c + 1] > start[c]) {
					ranges[nr] = start[c];
					ranges[nr + 1] = start[c + 1];
					nr += 2;
				}
			};
			if (r == 0) {
				add(cx * rows + cy);
			} else {
				int x0 = cx - r, x1 = cx + r, y0 = cy - r, y1 = cy + r;
				for (int gx = std::max(x0, 0); gx <= std::min(x1, sx); gx++) {
					if (y0 >= 0) add(gx * rows + y0);
					if (y1 <= sy) add(gx * rows + y1);
				}
				for (int gy = std::max(y0 + 1, 0); gy <= std::min(y1 - 1, sy); gy++) {
					if (x0 >= 0) add(x0 * rows + gy);
					if (x1 <= sx) add(x1 * rows + gy);
				}
			}

			int pairs = nr / 2;
			int salt = 0;
			if (SHUFFLE) {
				salt = (int)((((int64_t)i * 73856093) ^ ((int64_t)shuffle * 19349663) ^ ((int64_t)r * 83492791)) & 0x7fffffff);
			}
			for (int q = 0; q < pairs && n < max_flock; q++) {
				int ri = SHUFFLE ? ((q + salt % std::max(pairs, 1)) % pairs) * 2 : q * 2;
				int k0 = ranges[ri], k1 = ranges[ri + 1], len = k1 - k0;
				int off = SHUFFLE ? (salt >> 3) % len : 0;
				for (int kk = 0; kk < len; kk++) {
					int k = k0 + kk + off;
					if (SHUFFLE && k >= k1) k -= len;
					int j = it[k];
					if (j == i) continue;
					float ox = PX[j], oy = PY[j];
					float dx = ox - x, dy = oy - y;
					float d2 = dx * dx + dy * dy;
					if (d2 < view2) {
						n++;
						align_x += VX[j];
						align_y += VY[j];
						center_x += ox;
						center_y += oy;
						if (d2 < avoid2 && d2 > 0.0f) {
							// push away, fading smoothly to nothing at the edge of personal space
							float push = 1.0f / std::sqrt(d2) - 1.0f / avoid_distance;
							avoid_x -= dx * push;
							avoid_y -= dy * push;
						}
						if (n == max_flock) break;
					}
				}
			}
			if (n >= max_flock) break;
		}
	} else {
		// Random sampling. Perception (alignment, cohesion) takes its sample from every cell in the
		// view in a random order, so it is not biased toward the square cell the boid sits in.
		const int r = reach;
		int nr = 0;
		for (int gx = std::max(cx - r, 0); gx <= std::min(cx + r, sx); gx++) {
			for (int gy = std::max(cy - r, 0); gy <= std::min(cy + r, sy); gy++) {
				int c = gx * rows + gy;
				if (start[c + 1] > start[c] && nr < 126) {
					ranges[nr] = start[c];
					ranges[nr + 1] = start[c + 1];
					nr += 2;
				}
			}
		}
		int pairs = nr / 2;
		uint32_t rng = (uint32_t)(((int64_t)i * 73856093) ^ ((int64_t)shuffle * 19349663)) | 1u;
		auto next = [&rng]() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; };
		for (int q = pairs - 1; q > 0; q--) { // shuffle the cell order
			int w = (int)(next() % (uint32_t)(q + 1));
			std::swap(ranges[q * 2], ranges[w * 2]);
			std::swap(ranges[q * 2 + 1], ranges[w * 2 + 1]);
		}
		for (int q = 0; q < pairs && n < max_flock; q++) {
			int k0 = ranges[q * 2], k1 = ranges[q * 2 + 1], len = k1 - k0;
			int off = (int)(next() % (uint32_t)len);
			for (int kk = 0; kk < len; kk++) {
				int k = k0 + kk + off;
				if (k >= k1) k -= len;
				int j = it[k];
				if (j == i) continue;
				float dx = PX[j] - x, dy = PY[j] - y;
				if (dx * dx + dy * dy < view2) {
					n++;
					align_x += VX[j];
					align_y += VY[j];
					center_x += PX[j];
					center_y += PY[j];
					if (n == max_flock) break;
				}
			}
		}
		// Separation looks at everyone inside personal space, whatever the perception cap is
		// (up to SEP_CAP of them, so a very dense crowd stays cheap).
		const int ra = (int)std::ceil(avoid_distance / cell_size);
		int close = 0, looked = 0;
		for (int gx = std::max(cx - ra, 0); gx <= std::min(cx + ra, sx) && close < SEP_CAP && looked < SEP_LOOK; gx++) {
			for (int gy = std::max(cy - ra, 0); gy <= std::min(cy + ra, sy) && close < SEP_CAP && looked < SEP_LOOK; gy++) {
				int c = gx * rows + gy;
				for (int k = start[c]; k < start[c + 1] && close < SEP_CAP && looked < SEP_LOOK; k++) {
					looked++;
					int j = it[k];
					if (j == i) continue;
					float dx = PX[j] - x, dy = PY[j] - y;
					float d2 = dx * dx + dy * dy;
					if (d2 < avoid2 && d2 > 0.0f) {
						float push = 1.0f / std::sqrt(d2) - 1.0f / avoid_distance;
						avoid_x -= dx * push;
						avoid_y -= dy * push;
						close++;
					}
				}
			}
		}
	}

	auto unit = [](float ax, float ay, float &ox, float &oy) {
		float l2 = ax * ax + ay * ay;
		if (l2 > 0.0f) {
			float l = std::sqrt(l2);
			ox = ax / l;
			oy = ay / l;
		} else {
			ox = oy = 0.0f;
		}
	};
	out.n = n;
	if (n > 0) {
		unit(align_x, align_y, out.ali_x, out.ali_y);
		unit(center_x / n - x, center_y / n - y, out.coh_x, out.coh_y);
	} else {
		out.ali_x = out.ali_y = out.coh_x = out.coh_y = 0.0f;
	}
	float se2 = avoid_x * avoid_x + avoid_y * avoid_y;
	if (se2 > 1.0f) { // a crowd pushes at full strength, a single far neighbour only a little
		unit(avoid_x, avoid_y, out.sep_x, out.sep_y);
	} else {
		out.sep_x = avoid_x;
		out.sep_y = avoid_y;
	}
}

// ---------------------------------------------------------------- step

void BoidSim::run(int chunks, bool parallel, void (BoidSim::*fn)(int)) {
	if (parallel) {
		pool().run(chunks, [this, fn](int c) { (this->*fn)(c); });
	} else {
		for (int c = 0; c < chunks; c++) (this->*fn)(c);
	}
}

void BoidSim::move_chunk(int chunk) {
	int first = chunk * CHUNK, last = std::min(first + CHUNK, count);
	for (int i = first; i < last; i++) {
		px[i] += vx[i] * delta;
		py[i] += vy[i] * delta;
		if (!stay_on_screen) {
			px[i] = px[i] - screen.x * std::floor(px[i] / screen.x);
			py[i] = py[i] - screen.y * std::floor(py[i] / screen.y);
		} else {
			// last resort if the soft wall push was not enough: stop at the edge
			if (px[i] < 0.0f) { px[i] = 0.0f; vx[i] = std::max(vx[i], 0.0f); }
			else if (px[i] > screen.x) { px[i] = screen.x; vx[i] = std::min(vx[i], 0.0f); }
			if (py[i] < 0.0f) { py[i] = 0.0f; vy[i] = std::max(vy[i], 0.0f); }
			else if (py[i] > screen.y) { py[i] = screen.y; vy[i] = std::min(vy[i], 0.0f); }
		}
		int cx = std::clamp((int)std::floor(px[i] / cell_size), 0, sx);
		int cy = std::clamp((int)std::floor(py[i] / cell_size), 0, sy);
		cell_x[i] = cx;
		cell_y[i] = cy;
		cell_of[i] = cx * rows + cy;
	}
}

void BoidSim::steer_chunk(int chunk) {
	int first = chunk * CHUNK, last = std::min(first + CHUNK, count);
	const bool neon = uses_hue();
	const float mix_k = 1.0f - std::exp(-COLOUR_MIX_RATE * 2.0f * delta);
	const float source_k = 1.0f - std::exp(-COLOUR_SOURCE_RATE * 2.0f * delta);
	const bool shuffled = random_sampling;

	for (int i = first; i < last; i++) {
		float x = px[i], y = py[i];
		float avoid_x = 0, avoid_y = 0;
		if (stay_on_screen) {
			avoid_x = (std::max(WALL_MARGIN - x, 0.0f) - std::max(WALL_MARGIN - (screen.x - x), 0.0f)) / WALL_MARGIN * SCREEN_AVOID_FORCE;
			avoid_y = (std::max(WALL_MARGIN - y, 0.0f) - std::max(WALL_MARGIN - (screen.y - y), 0.0f)) / WALL_MARGIN * SCREEN_AVOID_FORCE;
		}

		Neighbours nb;
		if (shuffled) query<true>(i, frame, nb);
		else query<false>(i, 0, nb);
		flock_size[i] = nb.n;

		if (neon && ((i + frame) & 1) == 0) {
			float ma, mb;
			int mn;
			neighbourhood_hues(i, ma, mb, mn);
			float hx0 = hue_x[i], hy0 = hue_y[i];
			float around = std::sqrt(ma * ma + mb * mb);
			bool alone = mn <= COLOUR_LONER_COUNT;
			if (around > 0.0001f && !alone) {
				hx0 += (ma / around - hx0) * mix_k;
				hy0 += (mb / around - hy0) * mix_k;
			}
			float field = (x * 0.0042f + y * 0.0031f) + 1.6f * std::sin(y * 0.0021f + colour_time * 0.07f) + colour_time * 0.05f;
			hx0 += (std::cos(field) - hx0) * source_k;
			hy0 += (std::sin(field) - hy0) * source_k;
			float rnd = float((((int64_t)i * 73856093 ^ (int64_t)frame * 19349663) >> 5) & 1023) / 511.5f - 1.0f;
			float turn = rnd * (alone ? COLOUR_LONER_JITTER : COLOUR_JITTER);
			float nx = hx0 - hy0 * turn, ny = hy0 + hx0 * turn;
			float norm = std::sqrt(nx * nx + ny * ny);
			if (norm > 0.0001f) {
				hue_x[i] = nx / norm;
				hue_y[i] = ny / norm;
			}
		}

		float ax = nb.ali_x * alignment + nb.coh_x * cohesion + nb.sep_x * separation;
		float ay = nb.ali_y * alignment + nb.coh_y * cohesion + nb.sep_y * separation;
		if (!targets.empty()) {
			float tx = 0, ty = 0;
			for (const Vector2 &t : targets) {
				float dx = t.x - x, dy = t.y - y;
				float l = std::sqrt(dx * dx + dy * dy);
				if (l > 0) {
					tx += dx / l;
					ty += dy / l;
				}
			}
			ax += tx / targets.size() * target_force;
			ay += ty / targets.size() * target_force;
		}

		ax += (sax[i] - ax) * smoothing;
		ay += (say[i] - ay) * smoothing;
		sax[i] = ax;
		say[i] = ay;
		ax += avoid_x; // the wall push is not smoothed: it has to act at once
		ay += avoid_y;

		float ux = vx[i] + ax, uy = vy[i] + ay;
		float len = std::sqrt(ux * ux + uy * uy);
		if (len > max_speed) {
			ux *= max_speed / len;
			uy *= max_speed / len;
			len = max_speed;
		}
		if (len < min_speed && len > 0.0001f) { // continuous: speed is just held at the minimum
			ux *= min_speed / len;
			uy *= min_speed / len;
		}
		nvx[i] = ux;
		nvy[i] = uy;
	}

	draw_range(first, last);
}

void BoidSim::step(double p_delta) {
	if (count == 0) return;
	delta = (float)p_delta;
	frame = (frame + 1) & 0xffff;
	colour_time += delta;
	configure_grid();
	int chunks = (count + CHUNK - 1) / CHUNK;
	bool par = threaded && chunks > 1;

	run(chunks, par && count >= PARALLEL_MOVE_MIN, &BoidSim::move_chunk);
	bucket();
	if (uses_hue()) sum_hues_by_cell();
	run(chunks, par, &BoidSim::steer_chunk);

	vx.swap(nvx);
	vy.swap(nvy);
}

// ---------------------------------------------------------------- drawing

void BoidSim::refresh_visuals() {
	if (count > 0) {
		if (cell_x.empty() || (int)cell_x.size() != count) configure_grid();
		draw_range(0, count);
	}
}

void BoidSim::draw_range(int first, int last) {
	const bool neon = look == LOOK_NEON;
	const float max_flock_f = (float)max_flock;
	float *B = body.data();
	float *G = glow.data();

	for (int i = first; i < last; i++) {
		float x = px[i], y = py[i];
		float hx = nvx[i], hy = nvy[i];
		if (hx == 0.0f && hy == 0.0f) {
			hx = vx[i];
			hy = vy[i];
		}
		float heading = std::atan2(hy, hx);
		float c = std::cos(heading), s = std::sin(heading);

		float h = highlight[i];
		int n = flock_size[i];
		if (n && h < float(n) / max_flock_f) h += 0.01f;
		else if (h > 0) h -= 0.01f;
		highlight[i] = h;

		float *b = B + (size_t)i * BODY_STRIDE;
		if (look == LOOK_DROPLETS || look == LOOK_FLUID) {
			// a blob in the density field: R = density, G/B = the boid's colour direction
			float blob = blob_size / HALO_TEX;
			b[0] = blob; b[1] = 0; b[2] = 0; b[3] = x;
			b[4] = 0; b[5] = blob; b[6] = 0; b[7] = y;
			b[8] = 1.0f; b[9] = hue_x[i]; b[10] = hue_y[i]; b[11] = 1.0f;
			continue;
		}
		if (look == LOOK_WATER) {
			// a soft dot that pushes on the wave simulation; Flock.gd draws these into it
			float wake = WAKE_SIZE / HALO_TEX;
			b[0] = wake; b[1] = 0; b[2] = 0; b[3] = x;
			b[4] = 0; b[5] = wake; b[6] = 0; b[7] = y;
			b[8] = WAKE_AMP; b[9] = 0; b[10] = 0; b[11] = 1.0f;
			continue;
		}
		if (neon) {
			float speed = std::sqrt(hx * hx + hy * hy);
			float crowd = std::clamp(h, 0.0f, 1.0f);
			float hue_t = (std::atan2(hue_y[i], hue_x[i]) + 3.14159265f) / 6.2831853f;
			int hi = (int)(hue_t * (PALETTE_HUES - 0.001f));
			int ci = (int)(crowd * (PALETTE_CROWD - 0.001f));
			const float *tint = &palette[((size_t)hi * PALETTE_CROWD + ci) * 3];
			float length = NEON_TAIL_BASE + speed * NEON_TAIL_PER_SPEED;
			float tail_x = length / COMET_W, tail_y = NEON_WIDTH / COMET_H;
			b[0] = c * tail_x;
			b[1] = -s * tail_y;
			b[2] = 0;
			b[3] = x - c * length * 0.4f;
			b[4] = s * tail_x;
			b[5] = c * tail_y;
			b[6] = 0;
			b[7] = y - s * length * 0.4f;
			b[8] = tint[0];
			b[9] = tint[1];
			b[10] = tint[2];
			b[11] = 1.0f;
			if (glow_on) {
				float *g = G + (size_t)i * BODY_STRIDE;
				float halo = NEON_HALO_SIZE / HALO_TEX;
				g[0] = halo; g[1] = 0; g[2] = 0; g[3] = x;
				g[4] = 0; g[5] = halo; g[6] = 0; g[7] = y;
				g[8] = tint[0]; g[9] = tint[1]; g[10] = tint[2];
				g[11] = 0.012f + 0.03f * crowd;
			}
		} else {
			if (glow_on) {
				float *g = G + (size_t)i * 8;
				g[0] = CROW_GLOW_SCALE; g[1] = 0; g[2] = 0; g[3] = x;
				g[4] = 0; g[5] = CROW_GLOW_SCALE; g[6] = 0; g[7] = y;
			}
			b[0] = -ARROW_SCALE * s;
			b[1] = ARROW_SCALE * c;
			b[2] = 0;
			b[3] = x + ARROW_OFFSET * c;
			b[4] = ARROW_SCALE * c;
			b[5] = ARROW_SCALE * s;
			b[6] = 0;
			b[7] = y + ARROW_OFFSET * s;
			b[8] = 0;
			b[9] = h;
			b[10] = 0;
			b[11] = 1.0f;
		}
	}
}

PackedFloat32Array BoidSim::get_body_buffer() const {
	PackedFloat32Array a;
	a.resize((int64_t)count * BODY_STRIDE);
	if (count) std::memcpy(a.ptrw(), body.data(), (size_t)count * BODY_STRIDE * sizeof(float));
	return a;
}

PackedFloat32Array BoidSim::get_glow_buffer() const {
	size_t stride = look == LOOK_CROW ? 8 : BODY_STRIDE;
	PackedFloat32Array a;
	a.resize((int64_t)count * stride);
	if (count) std::memcpy(a.ptrw(), glow.data(), (size_t)count * stride * sizeof(float));
	return a;
}
