extends RefCounted
## Pure data: lower layer holding wires (1 cell each). Independent of the main
## layer, so wires never block modules. ZERO rendering dependencies.
##
## Adjacent wire cells auto-connect. Every wire has an 'enabled' flag that the
## player toggles with a double click; a link between two neighbours is active
## only when BOTH wires are enabled.

signal changed

const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

var width: int = 0
var height: int = 0
## Shared or standalone mask of valid hull cells: Vector2i -> true
var _valid_cells: Dictionary = {}
## cell -> { "id": String, "enabled": bool }
var _wires: Dictionary = {}


func _init(p_width: int = 1, p_height: int = 1) -> void:
	width = maxi(p_width, 1)
	height = maxi(p_height, 1)
	for y in height:
		for x in width:
			_valid_cells[Vector2i(x, y)] = true


## Shares the platform's hull dictionary directly (zero copy, always in sync).
func bind_valid_cells(cells: Dictionary) -> void:
	_valid_cells = cells
	changed.emit()


func in_bounds(cell: Vector2i) -> bool:
	return _valid_cells.has(cell)



func has_wire(cell: Vector2i) -> bool:
	return _wires.has(cell)


func get_wire_id(cell: Vector2i) -> String:
	if not _wires.has(cell):
		return ""
	return _wires[cell]["id"]


func is_enabled(cell: Vector2i) -> bool:
	return _wires.has(cell) and _wires[cell]["enabled"]


func get_wire_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in _wires.keys():
		out.append(c)
	return out


func get_wire_count() -> int:
	return _wires.size()


func can_place(cell: Vector2i) -> bool:
	return in_bounds(cell) and not _wires.has(cell)


func place(cell: Vector2i, wire_id: String = "wire_basic") -> bool:
	if not can_place(cell):
		return false
	_wires[cell] = {"id": wire_id, "enabled": true}
	changed.emit()
	return true


func remove(cell: Vector2i) -> bool:
	if not _wires.has(cell):
		return false
	_wires.erase(cell)
	changed.emit()
	return true


## Moves a wire to a free cell, keeping its enabled flag.
func move(from_cell: Vector2i, to_cell: Vector2i) -> bool:
	if not _wires.has(from_cell) or from_cell == to_cell:
		return false
	if not can_place(to_cell):
		return false
	var data: Dictionary = _wires[from_cell]
	_wires.erase(from_cell)
	_wires[to_cell] = data
	changed.emit()
	return true


## Double-click action. Returns the new state, or false if there is no wire.
func toggle_connection(cell: Vector2i) -> bool:
	if not _wires.has(cell):
		return false
	_wires[cell]["enabled"] = not _wires[cell]["enabled"]
	changed.emit()
	return _wires[cell]["enabled"]


func set_enabled(cell: Vector2i, value: bool) -> void:
	if _wires.has(cell) and _wires[cell]["enabled"] != value:
		_wires[cell]["enabled"] = value
		changed.emit()


## True when two orthogonally adjacent cells are linked by an active connection.
func are_connected(a: Vector2i, b: Vector2i) -> bool:
	if absi(a.x - b.x) + absi(a.y - b.y) != 1:
		return false
	return is_enabled(a) and is_enabled(b)


## Active neighbour cells of a wire cell.
func get_connections(cell: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not is_enabled(cell):
		return out
	for d in DIRS:
		if is_enabled(cell + d):
			out.append(cell + d)
	return out


## 4-bit mask (bit0 up, bit1 right, bit2 down, bit3 left) of active links.
## Renderers use it to pick a wire tile shape.
func get_connection_mask(cell: Vector2i) -> int:
	var mask := 0
	if not is_enabled(cell):
		return 0
	for i in DIRS.size():
		if is_enabled(cell + DIRS[i]):
			mask |= (1 << i)
	return mask


## All cells reachable from 'start' through active links (includes start).
func get_network(start: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not is_enabled(start):
		return out
	var seen := {start: true}
	var stack: Array[Vector2i] = [start]
	while not stack.is_empty():
		var c: Vector2i = stack.pop_back()
		out.append(c)
		for n in get_connections(c):
			if not seen.has(n):
				seen[n] = true
				stack.append(n)
	return out
