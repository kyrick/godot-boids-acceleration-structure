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
	_cell_start.fill(0)
	for i in _count:
		var cx := clampi(int(floorf(_px[i] / cell_size)), 0, _sx)
		var cy := clampi(int(floorf(_py[i] / cell_size)), 0, _sy)
		var cell := cx * _rows + cy
		_cell_x[i] = cx
		_cell_y[i] = cy
		_cell_of[i] = cell
		_cell_start[cell + 1] += 1

	for c in _cell_start.size() - 1:
		_cell_start[c + 1] += _cell_start[c]

	var cursor := _cell_start.duplicate()
	for i in _count:
		var cell := _cell_of[i]
		_items[cursor[cell]] = i
		cursor[cell] += 1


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

	# List the item ranges of the cells to search, nearest ring first.
	# Ring r is every cell r steps away (Chebyshev distance).
	var start := _cell_start
	var rows := _rows
	var nr := 0
	var c := cx * rows + cy
	if start[c + 1] > start[c]:
		ranges[0] = start[c]
		ranges[1] = start[c + 1]
		nr = 2
	var reach := ceili(view_distance / cell_size)
	for r in range(1, reach + 1):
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

	var view2 := view_distance * view_distance
	var avoid2 := avoid_distance * avoid_distance
	var n := 0
	var align_x := 0.0
	var align_y := 0.0
	var center_x := 0.0
	var center_y := 0.0
	var avoid_x := 0.0
	var avoid_y := 0.0
	var ri := 0
	while ri < nr and n < max_count:
		for k in range(ranges[ri], ranges[ri + 1]):
			if n == max_count:
				break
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
				if d2 < avoid2:
					avoid_x -= dx
					avoid_y -= dy
		ri += 2

	var cohesion := Vector2.ZERO
	var alignment := Vector2.ZERO
	if n > 0:
		alignment = Vector2(align_x, align_y).normalized()
		cohesion = (Vector2(center_x, center_y) / n - Vector2(x, y)).normalized()
	var separation := Vector2(avoid_x, avoid_y).normalized()
	out[0] = cohesion.x
	out[1] = cohesion.y
	out[2] = alignment.x
	out[3] = alignment.y
	out[4] = separation.x
	out[5] = separation.y
	return n
