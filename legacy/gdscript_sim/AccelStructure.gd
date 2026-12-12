extends RefCounted
## Uniform spatial grid used to find nearby boids quickly.
##
## Everything lives in flat packed arrays (no per-cell arrays, no Node
## references) so the neighbour loop in query() is plain number crunching.
## The grid does not copy body data: configure() keeps references to the
## caller's position/velocity arrays, so writes the caller makes are seen by
## later queries. One instance is reused every frame: configure(), rebuild(),
## then query() per body. After rebuild() the grid is only read, so query() can
## be called from many threads at once as long as each thread passes its own
## `out` and `ranges` scratch arrays.
##
## Cells are half the view distance wide, and query() searches every cell that
## can hold a neighbour, so it finds exactly the bodies a brute-force search
## would. Closer cells are searched first, so when the neighbour cap is hit the
## closest bodies are the ones kept.

## Smallest cell width in pixels, so a tiny view distance can't create a huge grid.
const MIN_CELL_SIZE := 16.0

var cell_size: float
## Grid size in cells. Cells run 0..size inclusive on each axis (Grid.gd draws this).
var size: Vector2

var _sx: int
var _sy: int
var _rows: int
var _count: int = 0

# per-body data, indexed by boid index (shared with the caller, not copied)
var _px := PackedFloat32Array()
var _py := PackedFloat32Array()
var _vx := PackedFloat32Array()
var _vy := PackedFloat32Array()
var _cell_x := PackedInt32Array()
var _cell_y := PackedInt32Array()
var _cell_of := PackedInt32Array()

# bodies bucketed by cell: cell c holds _items[_cell_start[c] .. _cell_start[c + 1])
var _cell_start := PackedInt32Array()
var _items := PackedInt32Array()


func configure(unscaled_size: Vector2, view_distance: float, px: PackedFloat32Array, py: PackedFloat32Array, vx: PackedFloat32Array, vy: PackedFloat32Array) -> void:
	_px = px
	_py = py
	_vx = vx
	_vy = vy
	_count = px.size()

	cell_size = maxf(view_distance / 2.0, MIN_CELL_SIZE)
	_sx = int(floor(unscaled_size.x / cell_size))
	_sy = int(floor(unscaled_size.y / cell_size))
	size = Vector2(_sx, _sy)
	_rows = _sy + 1

	var cells := (_sx + 1) * _rows
	if _cell_start.size() != cells + 1:
		_cell_start.resize(cells + 1)
	if _cell_x.size() != _count:
		_cell_x.resize(_count)
		_cell_y.resize(_count)
		_cell_of.resize(_count)
		_items.resize(_count)


## Bucket every body into its cell from the current positions.
func rebuild() -> void:
	compute_cells(0, _count)
	bucket()


## First half of rebuild(): work out which cell bodies [first, last) are in. Each
## body only writes its own slots, so ranges can be computed on different threads.
func compute_cells(first: int, last: int) -> void:
	var px := _px
	var py := _py
	for i in range(first, last):
		var cx := clampi(int(floorf(px[i] / cell_size)), 0, _sx)
		var cy := clampi(int(floorf(py[i] / cell_size)), 0, _sy)
		_cell_x[i] = cx
		_cell_y[i] = cy
		_cell_of[i] = cx * _rows + cy


## Second half of rebuild(), after compute_cells() covered every body: counting sort
## of the bodies into _items, grouped by cell.
func bucket() -> void:
	_cell_start.fill(0)
	var cell_of := _cell_of
	var start := _cell_start
	for i in _count:
		start[cell_of[i] + 1] += 1

	for c in start.size() - 1:
		start[c + 1] += start[c]

	var cursor := start.duplicate()
	var items := _items
	for i in _count:
		var cell := cell_of[i]
		items[cursor[cell]] = i
		cursor[cell] += 1


## For every cell, the sum of two per-body values over the bodies in it (e.g. a colour
## vector). Call after bucket(); serial. `sum_a` / `sum_b` are resized and overwritten.
func sum_by_cell(a: PackedFloat32Array, b: PackedFloat32Array, sum_a: PackedFloat32Array, sum_b: PackedFloat32Array) -> void:
	var cells := _cell_start.size() - 1
	if sum_a.size() != cells:
		sum_a.resize(cells)
		sum_b.resize(cells)
	sum_a.fill(0.0)
	sum_b.fill(0.0)
	var cell_of := _cell_of
	for i in _count:
		var c := cell_of[i]
		sum_a[c] += a[i]
		sum_b[c] += b[i]


## The cell sums from sum_by_cell() added up over the 3x3 cells around body i's own cell,
## and the number of bodies in them: out[0] = sum of sum_a, out[1] = sum of sum_b,
## out[2] = body count (including i). Read-only, safe to call from many threads.
func neighbourhood_sums(i: int, sum_a: PackedFloat32Array, sum_b: PackedFloat32Array, out: PackedFloat32Array) -> void:
	var cx := _cell_x[i]
	var cy := _cell_y[i]
	var y0 := maxi(cy - 1, 0)
	var y1 := mini(cy + 1, _sy)
	var start := _cell_start
	var a := 0.0
	var b := 0.0
	var n := 0
	for gx in range(maxi(cx - 1, 0), mini(cx + 1, _sx) + 1):
		var base := gx * _rows
		n += start[base + y1 + 1] - start[base + y0]
		for c in range(base + y0, base + y1 + 1):
			a += sum_a[c]
			b += sum_b[c]
	out[0] = a
	out[1] = b
	out[2] = n


## Flocking inputs for body i from the bodies within view_distance of it, up to
## max_count of them (closest cells first). Uses the bodies' current positions
## and the cells from the last rebuild(). Returns the neighbour count and writes
## three unit directions (zero if there are none) into `out`:
##   out[0], out[1]  towards the neighbours' centre (cohesion)
##   out[2], out[3]  along their average heading (alignment)
##   out[4], out[5]  away from the ones closer than avoid_distance (separation)
## `out` needs 6 floats and `ranges` 64 ints; they are scratch space owned by the caller.
func query(i: int, view_distance: float, avoid_distance: float, max_count: int, out: PackedFloat32Array, ranges: PackedInt32Array) -> int:
	var px := _px
	var py := _py
	var vx := _vx
	var vy := _vy
	var items := _items
	var x := px[i]
	var y := py[i]
	var cx := _cell_x[i]
	var cy := _cell_y[i]

	var start := _cell_start
	var rows := _rows
	var reach := ceili(view_distance / cell_size)
	var view2 := view_distance * view_distance
	var avoid2 := avoid_distance * avoid_distance
	var n := 0
	var align_x := 0.0
	var align_y := 0.0
	var center_x := 0.0
	var center_y := 0.0
	var avoid_x := 0.0
	var avoid_y := 0.0

	# Ring r is every cell r steps away (Chebyshev distance), searched nearest ring
	# first. Each ring's item ranges are listed only once the closer rings turned out
	# not to fill the neighbour cap, which in a dense flock is almost always ring 0-1.
	for r in range(0, reach + 1):
		var nr := 0
		var c := cx * rows + cy
		if r == 0:
			if start[c + 1] > start[c]:
				ranges[0] = start[c]
				ranges[1] = start[c + 1]
				nr = 2
		else:
			var x0 := cx - r
			var x1 := cx + r
			var y0 := cy - r
			var y1 := cy + r
			for gx in range(maxi(x0, 0), mini(x1, _sx) + 1):
				if y0 >= 0:
					c = gx * rows + y0
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
				if y1 <= _sy:
					c = gx * rows + y1
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
			for gy in range(maxi(y0 + 1, 0), mini(y1 - 1, _sy) + 1):
				if x0 >= 0:
					c = x0 * rows + gy
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
				if x1 <= _sx:
					c = x1 * rows + gy
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2

		var ri := 0
		while ri < nr and n < max_count:
			for k in range(ranges[ri], ranges[ri + 1]):
				var j := items[k]
				if j == i:
					continue
				var ox := px[j]
				var oy := py[j]
				var dx := ox - x
				var dy := oy - y
				var d2 := dx * dx + dy * dy
				if d2 < view2:
					n += 1
					align_x += vx[j]
					align_y += vy[j]
					center_x += ox
					center_y += oy
					if d2 < avoid2 and d2 > 0.0:
						# push away, fading smoothly to nothing at the edge of personal space
						var push := 1.0 / sqrt(d2) - 1.0 / avoid_distance
						avoid_x -= dx * push
						avoid_y -= dy * push
					if n == max_count:
						break
			ri += 2
		if n >= max_count:
			break

	# unit vectors (zero when there is nothing to point at)
	var al := align_x * align_x + align_y * align_y
	if n > 0 and al > 0.0:
		al = sqrt(al)
		out[2] = align_x / al
		out[3] = align_y / al
	else:
		out[2] = 0.0
		out[3] = 0.0
	var co_x := 0.0
	var co_y := 0.0
	if n > 0:
		co_x = center_x / n - x
		co_y = center_y / n - y
	var co := co_x * co_x + co_y * co_y
	if co > 0.0:
		co = sqrt(co)
		out[0] = co_x / co
		out[1] = co_y / co
	else:
		out[0] = 0.0
		out[1] = 0.0
	var se := avoid_x * avoid_x + avoid_y * avoid_y
	if se > 1.0:  # a crowd pushes at full strength, a single far neighbour only a little
		se = sqrt(se)
		out[4] = avoid_x / se
		out[5] = avoid_y / se
	elif se > 0.0:
		out[4] = avoid_x
		out[5] = avoid_y
	else:
		out[4] = 0.0
		out[5] = 0.0
	return n


## Same as query(), but within each ring the cells, and within each cell the bodies,
## are visited starting from a pseudo-random point (a hash of i, the ring and `shuffle`,
## e.g. the frame number) instead of always the same one. It only matters when the
## cap cuts the search short: then the sample is varied but reproducible, instead of
## always the same bodies. With no cap hit the result equals query()'s.
func query_shuffled(i: int, view_distance: float, avoid_distance: float, max_count: int, out: PackedFloat32Array, ranges: PackedInt32Array, shuffle: int) -> int:
	var px := _px
	var py := _py
	var vx := _vx
	var vy := _vy
	var items := _items
	var x := px[i]
	var y := py[i]
	var cx := _cell_x[i]
	var cy := _cell_y[i]

	var start := _cell_start
	var rows := _rows
	var reach := ceili(view_distance / cell_size)
	var view2 := view_distance * view_distance
	var avoid2 := avoid_distance * avoid_distance
	var n := 0
	var align_x := 0.0
	var align_y := 0.0
	var center_x := 0.0
	var center_y := 0.0
	var avoid_x := 0.0
	var avoid_y := 0.0

	# Ring r is every cell r steps away (Chebyshev distance), searched nearest ring
	# first. Each ring's item ranges are listed only once the closer rings turned out
	# not to fill the neighbour cap, which in a dense flock is almost always ring 0-1.
	for r in range(0, reach + 1):
		var nr := 0
		var c := cx * rows + cy
		if r == 0:
			if start[c + 1] > start[c]:
				ranges[0] = start[c]
				ranges[1] = start[c + 1]
				nr = 2
		else:
			var x0 := cx - r
			var x1 := cx + r
			var y0 := cy - r
			var y1 := cy + r
			for gx in range(maxi(x0, 0), mini(x1, _sx) + 1):
				if y0 >= 0:
					c = gx * rows + y0
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
				if y1 <= _sy:
					c = gx * rows + y1
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
			for gy in range(maxi(y0 + 1, 0), mini(y1 - 1, _sy) + 1):
				if x0 >= 0:
					c = x0 * rows + gy
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2
				if x1 <= _sx:
					c = x1 * rows + gy
					if start[c + 1] > start[c]:
						ranges[nr] = start[c]
						ranges[nr + 1] = start[c + 1]
						nr += 2

		var pairs := nr / 2
		var salt := ((i * 73856093) ^ (shuffle * 19349663) ^ (r * 83492791)) & 0x7fffffff
		var q := 0
		while q < pairs and n < max_count:
			var ri := ((q + salt % maxi(pairs, 1)) % pairs) * 2
			q += 1
			var k0 := ranges[ri]
			var k1 := ranges[ri + 1]
			var len := k1 - k0
			var off := (salt >> 3) % len
			for kk in range(len):
				var k := k0 + kk + off
				if k >= k1:
					k -= len
				var j := items[k]
				if j == i:
					continue
				var ox := px[j]
				var oy := py[j]
				var dx := ox - x
				var dy := oy - y
				var d2 := dx * dx + dy * dy
				if d2 < view2:
					n += 1
					align_x += vx[j]
					align_y += vy[j]
					center_x += ox
					center_y += oy
					if d2 < avoid2 and d2 > 0.0:
						# push away, fading smoothly to nothing at the edge of personal space
						var push := 1.0 / sqrt(d2) - 1.0 / avoid_distance
						avoid_x -= dx * push
						avoid_y -= dy * push
					if n == max_count:
						break
		if n >= max_count:
			break

	# unit vectors (zero when there is nothing to point at)
	var al := align_x * align_x + align_y * align_y
	if n > 0 and al > 0.0:
		al = sqrt(al)
		out[2] = align_x / al
		out[3] = align_y / al
	else:
		out[2] = 0.0
		out[3] = 0.0
	var co_x := 0.0
	var co_y := 0.0
	if n > 0:
		co_x = center_x / n - x
		co_y = center_y / n - y
	var co := co_x * co_x + co_y * co_y
	if co > 0.0:
		co = sqrt(co)
		out[0] = co_x / co
		out[1] = co_y / co
	else:
		out[0] = 0.0
		out[1] = 0.0
	var se := avoid_x * avoid_x + avoid_y * avoid_y
	if se > 1.0:  # a crowd pushes at full strength, a single far neighbour only a little
		se = sqrt(se)
		out[4] = avoid_x / se
		out[5] = avoid_y / se
	elif se > 0.0:
		out[4] = avoid_x
		out[5] = avoid_y
	else:
		out[4] = 0.0
		out[5] = 0.0
	return n
