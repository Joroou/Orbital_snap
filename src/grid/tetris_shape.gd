extends RefCounted
## Pure 2D boolean matrix describing the footprint of a module or item.
## No rendering dependencies. Coordinates: x grows right, y grows down.
## Rotation and flip mutate the shape in place and return self for chaining.
## Note: no class_name on purpose; other scripts use preload() so the project
## also works headless without a global class cache.

var width: int = 0
var height: int = 0
## _m[y][x] -> bool (true = filled cell)
var _m: Array = []


## Builds a shape from rows of text, e.g. ["XXX", ".X."]. 'X' or '#' = filled.
static func from_rows(rows: Array):
	var s = (load("res://src/grid/tetris_shape.gd") as GDScript).new()
	var w := 0
	for r in rows:
		w = maxi(w, String(r).length())
	s._m = _make_matrix(w, rows.size())
	s.width = w
	s.height = rows.size()
	for y in rows.size():
		var line := String(rows[y])
		for x in line.length():
			var ch := line[x]
			s._m[y][x] = (ch == "X" or ch == "#")
	return s


## Builds a shape from a matrix m[y][x] of bool/int values.
static func from_matrix(m: Array):
	var rows: Array = []
	for row in m:
		var line := ""
		for v in row:
			line += "X" if v else "."
		rows.append(line)
	return from_rows(rows)


## Fully filled rectangle.
static func rect(w: int, h: int):
	var rows: Array = []
	for y in h:
		rows.append("X".repeat(w))
	return from_rows(rows)


static func _make_matrix(w: int, h: int) -> Array:
	var m: Array = []
	for y in h:
		var row: Array = []
		row.resize(w)
		row.fill(false)
		m.append(row)
	return m


func duplicate():
	return get_script().from_rows(to_rows())


## Rotates 90 degrees clockwise (hotkey E).
func rotate_cw():
	var nm := _make_matrix(height, width)
	for y in height:
		for x in width:
			nm[x][height - 1 - y] = _m[y][x]
	_m = nm
	var old_w := width
	width = height
	height = old_w
	return self


## Rotates 90 degrees counter-clockwise (hotkey Q).
func rotate_ccw():
	var nm := _make_matrix(height, width)
	for y in height:
		for x in width:
			nm[width - 1 - x][y] = _m[y][x]
	_m = nm
	var old_w := width
	width = height
	height = old_w
	return self


## Mirrors the shape horizontally (hotkey F).
func flip():
	for y in height:
		_m[y].reverse()
	return self


func is_filled(x: int, y: int) -> bool:
	if x < 0 or y < 0 or x >= width or y >= height:
		return false
	return _m[y][x]


## Filled cells in row-major order, relative to the shape's top-left corner.
func get_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in height:
		for x in width:
			if _m[y][x]:
				cells.append(Vector2i(x, y))
	return cells


func cell_count() -> int:
	var n := 0
	for y in height:
		for x in width:
			if _m[y][x]:
				n += 1
	return n


func get_size() -> Vector2i:
	return Vector2i(width, height)


func to_rows() -> Array:
	var rows: Array = []
	for y in height:
		var line := ""
		for x in width:
			line += "X" if _m[y][x] else "."
		rows.append(line)
	return rows


func equals(other) -> bool:
	if other == null or other.width != width or other.height != height:
		return false
	return other.to_rows() == to_rows()
