extends RefCounted
## Uniform spatial grid used to find nearby boids quickly.
##
## Everything lives in flat packed arrays (no per-cell arrays, no Node
## references) so the neighbour loop in query() is plain number crunching.
## One instance is reused every frame: call configure(), set_body() for each
## boid, rebuild(), then query() per boid.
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

# per-body data, indexed by boid index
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

# accumulators shared with _scan_cell (GDScript can't pass floats by reference)
var _n: int
var _align_x: float
var _align_y: float
var _center_x: float
var _center_y: float
var _avoid_x: float
var _avoid_y: float


func configure(unscaled_size: Vector2, view_distance: float, body_count: int) -> void:
	cell_size = maxf(view_distance / 2.0, MIN_CELL_SIZE)
	_sx = int(floor(unscaled_size.x / cell_size))
	_sy = int(floor(unscaled_size.y / cell_size))
	size = Vector2(_sx, _sy)
	_rows = _sy + 1
	_count = body_count

	var cells := (_sx + 1) * _rows
	if _cell_start.size() != cells + 1:
		_cell_start.resize(cells + 1)
	if _px.size() != body_count:
		_px.resize(body_count)
		_py.resize(body_count)
		_vx.resize(body_count)
		_vy.resize(body_count)
		_cell_x.resize(body_count)
		_cell_y.resize(body_count)
		_cell_of.resize(body_count)
		_items.resize(body_count)


func set_body(i: int, pos: Vector2, vel: Vector2) -> void:
	_px[i] = pos.x
	_py[i] = pos.y
	_vx[i] = vel.x
	_vy[i] = vel.y


## Bucket every body into its cell. Call after set_body() for all bodies.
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


## Update a body's position/velocity after it moves. It stays in the cell it
## was bucketed into by rebuild() until the next frame.
func update_body(i: int, pos: Vector2, vel: Vector2) -> void:
	_px[i] = pos.x
	_py[i] = pos.y
	_vx[i] = vel.x
	_vy[i] = vel.y


## Flocking inputs for body i from the bodies in its cell and the cells around it.
## Returns [cohesion_dir, alignment_dir, separation_dir, neighbour_count].
func query(i: int, view_distance: float, avoid_distance: float, max_count: int) -> Array:
	_n = 0
	_align_x = 0.0
	_align_y = 0.0
	_center_x = 0.0
	_center_y = 0.0
	_avoid_x = 0.0
	_avoid_y = 0.0

	var x := _px[i]
	var y := _py[i]
	var view2 := view_distance * view_distance
	var avoid2 := avoid_distance * avoid_distance

	var cx := _cell_x[i]
	var cy := _cell_y[i]
	_scan_cell(cx * _rows + cy, i, x, y, view2, avoid2, max_count)

	# Search outward in square rings: ring r is every cell r steps away
	# (Chebyshev distance), so closer cells are searched first.
	var reach := ceili(view_distance / cell_size)
	for r in range(1, reach + 1):
		if _n == max_count:
			break
		var x0 := cx - r
		var x1 := cx + r
		var y0 := cy - r
		var y1 := cy + r
		for gx in range(maxi(x0, 0), mini(x1, _sx) + 1):
			if y0 >= 0:
				_scan_cell(gx * _rows + y0, i, x, y, view2, avoid2, max_count)
			if y1 <= _sy:
				_scan_cell(gx * _rows + y1, i, x, y, view2, avoid2, max_count)
		for gy in range(maxi(y0 + 1, 0), mini(y1 - 1, _sy) + 1):
			if x0 >= 0:
				_scan_cell(x0 * _rows + gy, i, x, y, view2, avoid2, max_count)
			if x1 <= _sx:
				_scan_cell(x1 * _rows + gy, i, x, y, view2, avoid2, max_count)

	var center := Vector2.ZERO
	var align := Vector2.ZERO
	if _n > 0:
		align = Vector2(_align_x, _align_y) / _n
		center = (Vector2(_center_x, _center_y) / _n - Vector2(x, y)).normalized()
	return [center.normalized(),
			align.normalized(),
			Vector2(_avoid_x, _avoid_y).normalized(),
			_n]


func _scan_cell(cell: int, self_i: int, x: float, y: float, view2: float, avoid2: float, max_count: int) -> void:
	for k in range(_cell_start[cell], _cell_start[cell + 1]):
		if _n == max_count:
			return
		var j := _items[k]
		if j == self_i:
			continue
		var ox := _px[j]
		var oy := _py[j]
		var dx := ox - x
		var dy := oy - y
		var d2 := dx * dx + dy * dy
		if d2 < view2:
			_n += 1
			_align_x += _vx[j]
			_align_y += _vy[j]
			_center_x += ox
			_center_y += oy
			if d2 < avoid2:
				_avoid_x -= dx
				_avoid_y -= dy
