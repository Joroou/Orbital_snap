extends RefCounted
## Pure data: 2D occupancy table for one layer (platform main layer, or one
## named inventory grid). ZERO rendering/Node dependencies.
## Entries are GridEntry-like objects (need: shape, origin, uid).

## Emitted after any structural change (place/remove/move). Renderers listen.
signal changed
signal entry_placed(entry)
signal entry_removed(entry)

var width: int = 0
var height: int = 0
var bounds: Rect2i = Rect2i()
## Optional extra rule: Callable(entry, pos: Vector2i) -> bool.
## Used e.g. by inventories for nesting/tag filters.
var placement_filter: Callable = Callable()

## cell: Vector2i -> true (allowed cells for placement)
var _valid_cells: Dictionary = {}
## cell: Vector2i -> entry
var _cells: Dictionary = {}
## uid -> entry
var _entries: Dictionary = {}


func _init(p_width: int = 1, p_height: int = 1) -> void:
	set_valid_cells_rect(maxi(p_width, 1), maxi(p_height, 1))


func set_valid_cells_rect(w: int, h: int) -> void:
	_valid_cells.clear()
	for y in maxi(h, 1):
		for x in maxi(w, 1):
			_valid_cells[Vector2i(x, y)] = true
	_recompute_bounds()
	changed.emit()


## Builds valid cells from text rows like ["XXX", ".X."]. 'X' or '#' = filled.
func set_valid_cells_from_rows(rows: Array) -> void:
	_valid_cells.clear()
	for y in rows.size():
		var line := String(rows[y])
		for x in line.length():
			var ch := line[x]
			if ch == "X" or ch == "#":
				_valid_cells[Vector2i(x, y)] = true
	_recompute_bounds()
	changed.emit()


func set_valid_cells_dict(cells: Dictionary) -> void:
	_valid_cells = cells.duplicate()
	_recompute_bounds()
	changed.emit()


func get_valid_cells_ref() -> Dictionary:
	return _valid_cells


func is_valid_cell(cell: Vector2i) -> bool:
	return _valid_cells.has(cell)


func get_valid_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in _valid_cells.keys():
		out.append(c)
	return out


func get_valid_cell_count() -> int:
	return _valid_cells.size()


func get_bounds() -> Rect2i:
	return bounds


func add_valid_cell(cell: Vector2i) -> bool:
	if _valid_cells.has(cell):
		return false
	_valid_cells[cell] = true
	_recompute_bounds()
	changed.emit()
	return true


func remove_valid_cell(cell: Vector2i) -> bool:
	if not _valid_cells.has(cell):
		return false
	if _cells.has(cell):
		return false
	_valid_cells.erase(cell)
	_recompute_bounds()
	changed.emit()
	return true


func _recompute_bounds() -> void:
	if _valid_cells.is_empty():
		bounds = Rect2i()
		width = 0
		height = 0
		return
	var first := true
	var min_x := 0
	var min_y := 0
	var max_x := 0
	var max_y := 0
	for c in _valid_cells.keys():
		if first:
			min_x = c.x
			max_x = c.x
			min_y = c.y
			max_y = c.y
			first = false
		else:
			if c.x < min_x: min_x = c.x
			if c.x > max_x: max_x = c.x
			if c.y < min_y: min_y = c.y
			if c.y > max_y: max_y = c.y
	bounds = Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
	width = bounds.size.x
	height = bounds.size.y


func in_bounds(cell: Vector2i) -> bool:
	return _valid_cells.has(cell)


func get_entry_at(cell: Vector2i):
	return _cells.get(cell, null)


func is_cell_free(cell: Vector2i) -> bool:
	return in_bounds(cell) and not _cells.has(cell)


func has_entry(entry) -> bool:
	return entry != null and _entries.has(entry.uid)


func get_entries() -> Array:
	return _entries.values()


func get_entry_count() -> int:
	return _entries.size()


## True if the geometry fits (bounds + no overlap), ignoring the filter.
## 'ignore' (optional) is an entry whose current cells count as free.
func fits(entry, pos: Vector2i, ignore = null) -> bool:
	if entry == null or entry.shape == null:
		return false
	for c in entry.get_cells_at(pos):
		if not in_bounds(c):
			return false
		var occ = _cells.get(c, null)
		if occ != null and occ != ignore and occ != entry:
			return false
	return true


## Full check: geometry + placement_filter.
func can_place(entry, pos: Vector2i, ignore = null) -> bool:
	if not fits(entry, pos, ignore):
		return false
	if placement_filter.is_valid() and not placement_filter.call(entry, pos):
		return false
	return true


## Distinct entries overlapping the footprint of 'entry' at 'pos' (excluding itself).
func get_blockers(entry, pos: Vector2i) -> Array:
	var out: Array = []
	if entry == null or entry.shape == null:
		return out
	for c in entry.get_cells_at(pos):
		var occ = get_entry_at(c)
		if occ != null and occ != entry and not out.has(occ):
			out.append(occ)
	return out


func place(entry, pos: Vector2i) -> bool:
	if entry == null or has_entry(entry):
		return false
	if not can_place(entry, pos):
		return false
	_write(entry, pos)
	entry_placed.emit(entry)
	changed.emit()
	return true


## Removes the entry. Returns false if it is not in this grid.
func remove(entry) -> bool:
	if not has_entry(entry):
		return false
	_erase(entry)
	entry_removed.emit(entry)
	changed.emit()
	return true


## Moves (and re-validates with the entry's current shape) an entry already in the grid.
func move(entry, new_pos: Vector2i) -> bool:
	if not has_entry(entry):
		return false
	if not can_place(entry, new_pos, entry):
		return false
	_erase(entry)
	_write(entry, new_pos)
	changed.emit()
	return true


## Nearest valid top-left position for 'entry' around 'near'
## (distance = Manhattan, ties broken row-major). Returns Vector2i(-1,-1) if none.
func find_nearest_free_position(entry, near: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 1 << 30
	var start_y := bounds.position.y
	var end_y := bounds.end.y
	var start_x := bounds.position.x
	var end_x := bounds.end.x
	for y in range(start_y, end_y):
		for x in range(start_x, end_x):
			var p := Vector2i(x, y)
			var d: int = absi(p.x - near.x) + absi(p.y - near.y)
			if d >= best_d:
				continue
			if can_place(entry, p):
				best = p
				best_d = d
	return best


## First valid position scanning row-major. Returns Vector2i(-1,-1) if none.
func find_first_free_position(entry) -> Vector2i:
	var start_y := bounds.position.y
	var end_y := bounds.end.y
	var start_x := bounds.position.x
	var end_x := bounds.end.x
	for y in range(start_y, end_y):
		for x in range(start_x, end_x):
			var p := Vector2i(x, y)
			if can_place(entry, p):
				return p
	return Vector2i(-1, -1)


func clear() -> void:
	for e in _entries.values().duplicate():
		remove(e)


func _write(entry, pos: Vector2i) -> void:
	for c in entry.get_cells_at(pos):
		_cells[c] = entry
	entry.origin = pos
	_entries[entry.uid] = entry


## Scans the occupied dict instead of trusting entry.shape, so a shape mutated
## after placement can never leave stale cells behind.
func _erase(entry) -> void:
	for c in _cells.keys().duplicate():
		if _cells[c] == entry:
			_cells.erase(c)
	_entries.erase(entry.uid)
