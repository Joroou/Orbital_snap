extends RefCounted
## Pure data for one platform: the main module layer (GridModel), the wire
## layer below it (WireLayer), and active cross-platform docking links (V0.5).
## ZERO Node/rendering dependencies.

const GridModel = preload("res://src/grid/grid_model.gd")
const WireLayer = preload("res://src/grid/wire_layer.gd")
const InventoryModel = preload("res://src/inventory/inventory_model.gd")

## Incremented whenever the hull shape changes so colliders know to rebuild.
var hull_version: int = 0
var _cached_collision_rects: Array[Rect2i] = []
var _cached_rects_version: int = -1

var width: int = 5
var height: int = 7
## Main module layer. It is the "main" grid of world_inventory, so world drops
## use exactly the same rules / Item-on-Item logic as inventory windows.
var main_grid: GridModel = null
var wire_layer: WireLayer = null
## Wrapper exposing the main layer as an InventoryModel named "main".
var world_inventory: InventoryModel = null
## Active docking links to other platforms. Each link dictionary:
## { local_cell, local_dir, remote_platform, remote_cell, remote_dir, seam_pairs,
##   local_port, remote_port }
## where seam_pairs is an Array of { local_cell: Vector2i, remote_cell: Vector2i }.
var docked_links: Array = []
## Static platforms (e.g. future stations) prevent the whole docked cluster from moving.
var is_static: bool = false


const DIRS_4: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]


func _init(p_width: int = 5, p_height: int = 7) -> void:
	width = p_width
	height = p_height
	world_inventory = InventoryModel.new(0)
	main_grid = world_inventory.add_inventory("main", width, height)
	wire_layer = WireLayer.new(width, height)
	wire_layer.bind_valid_cells(main_grid.get_valid_cells_ref())


## Builds a platform from text rows (e.g. ["XXX", ".X."]).
static func from_layout(rows: Array):
	var p = (load("res://src/space/platform_model.gd") as GDScript).new(1, 1)
	p.main_grid.set_valid_cells_from_rows(rows)
	p.wire_layer.bind_valid_cells(p.main_grid.get_valid_cells_ref())
	p._sync_size_from_bounds()
	return p


## Builds a 1-cell platform at (0, 0) for newly bought platforms.
static func single_cell():
	return from_layout(["X"])


## Builds a platform from a preset id in the registry (e.g. "starter_shuttle").
## Supports both "layout": ["XXX", ...] and legacy "platform": {"width", "height"}.
static func from_preset(registry, preset_id: String):
	var preset: Dictionary = registry.get_preset(preset_id)
	if preset.is_empty():
		return null
	var p = null
	if preset.has("layout"):
		p = from_layout(Array(preset["layout"]))
	else:
		var size: Dictionary = preset.get("platform", {})
		p = (load("res://src/space/platform_model.gd") as GDScript).new(
				int(size.get("width", 5)), int(size.get("height", 7)))
	p.is_static = bool(preset.get("is_static", false))
	for spec in preset.get("world", []):
		var entry = registry.create_entry_from_spec(spec)
		if entry == null:
			continue
		for _r in posmod(int(spec.get("rot", 0)), 4):
			entry.rotate_cw()
		var pos := Vector2i(int(spec.get("x", 0)), int(spec.get("y", 0)))
		if not p.place_entry(entry, pos):
			registry.load_errors.append("Preset '%s': cannot place '%s' at %s" % [preset_id, entry.def_id, pos])
	return p


# ---------------------------------------------------------------- hull shape

func is_hull_cell(cell: Vector2i) -> bool:
	return main_grid.is_valid_cell(cell)


func get_hull_cells() -> Array[Vector2i]:
	return main_grid.get_valid_cells()


func get_hull_count() -> int:
	return main_grid.get_valid_cell_count()


func get_bounds() -> Rect2i:
	return main_grid.get_bounds()


func has_adjacent_hull_cell(cell: Vector2i) -> bool:
	for d in DIRS_4:
		if is_hull_cell(cell + d):
			return true
	return false


func can_add_hull_cell(cell: Vector2i) -> bool:
	if is_hull_cell(cell):
		return false
	return has_adjacent_hull_cell(cell)


func add_hull_cell(cell: Vector2i) -> bool:
	if not can_add_hull_cell(cell):
		return false
	if not main_grid.add_valid_cell(cell):
		return false
	_sync_size_from_bounds()
	wire_layer.changed.emit()
	return true


## Returns "" if 'cell' can be removed with a crowbar, otherwise reason code:
## "no_hull", "last_cell", "has_module", "has_wire", "splits_platform".
func get_hull_remove_block_reason(cell: Vector2i) -> String:
	if not is_hull_cell(cell):
		return "no_hull"
	if get_hull_count() <= 1:
		return "last_cell"
	if main_grid.get_entry_at(cell) != null:
		return "has_module"
	if wire_layer.has_wire(cell):
		return "has_wire"
	if _would_split_hull(cell):
		return "splits_platform"
	return ""


func can_remove_hull_cell(cell: Vector2i) -> bool:
	return get_hull_remove_block_reason(cell) == ""


func remove_hull_cell(cell: Vector2i) -> bool:
	if not can_remove_hull_cell(cell):
		return false
	if not main_grid.remove_valid_cell(cell):
		return false
	_sync_size_from_bounds()
	wire_layer.changed.emit()
	return true


## BFS over hull cells excluding 'removed'. Returns true if remaining cells
## break into 2+ disconnected 4-connected islands.
func _would_split_hull(removed: Vector2i) -> bool:
	var start_found := false
	var start_cell := Vector2i.ZERO
	for d in DIRS_4:
		var nb := removed + d
		if is_hull_cell(nb):
			start_cell = nb
			start_found = true
			break
	if not start_found:
		return false
	var target_count := get_hull_count() - 1
	var visited := {start_cell: true}
	var stack: Array[Vector2i] = [start_cell]
	while not stack.is_empty():
		var cur: Vector2i = stack.pop_back()
		for d in DIRS_4:
			var nb := cur + d
			if nb == removed or visited.has(nb) or not is_hull_cell(nb):
				continue
			visited[nb] = true
			stack.append(nb)
	return visited.size() < target_count


func _sync_size_from_bounds() -> void:
	var b := main_grid.get_bounds()
	width = b.size.x
	height = b.size.y
	hull_version += 1


## Merges hull cells into a minimal set of non-overlapping Rect2i (greedy meshing).
## Recomputed only when hull_version changes.
func get_collision_rects() -> Array[Rect2i]:
	if _cached_rects_version == hull_version:
		return _cached_collision_rects
	_cached_collision_rects.clear()
	_cached_rects_version = hull_version
	var b := get_bounds()
	if b.size.x <= 0 or b.size.y <= 0:
		return _cached_collision_rects
	var visited := {}
	for y in range(b.position.y, b.end.y):
		for x in range(b.position.x, b.end.x):
			var start := Vector2i(x, y)
			if visited.has(start) or not is_hull_cell(start):
				continue
			# Expand horizontally
			var rw := 1
			while x + rw < b.end.x:
				var next_x := Vector2i(x + rw, y)
				if visited.has(next_x) or not is_hull_cell(next_x):
					break
				rw += 1
			# Expand vertically while the entire row segment [x .. x + rw) is unvisited hull
			var rh := 1
			while y + rh < b.end.y:
				var can_grow := true
				for dx in rw:
					var probe := Vector2i(x + dx, y + rh)
					if visited.has(probe) or not is_hull_cell(probe):
						can_grow = false
						break
				if not can_grow:
					break
				rh += 1
			for dy in rh:
				for dx in rw:
					visited[Vector2i(x + dx, y + dy)] = true
			_cached_collision_rects.append(Rect2i(x, y, rw, rh))
	return _cached_collision_rects


## Places an entry on the layer it belongs to ("wire" entries go to the wire
## layer as single cells, everything else to the main layer).
func place_entry(entry, pos: Vector2i) -> bool:
	if entry.layer == "wire":
		return wire_layer.place(pos, entry.def_id)
	return main_grid.place(entry, pos)


func can_place_entry(entry, pos: Vector2i) -> bool:
	if entry.layer == "wire":
		return wire_layer.can_place(pos)
	return main_grid.can_place(entry, pos)


## Module under a cell of the main layer, or null.
func get_module_at(cell: Vector2i):
	return main_grid.get_entry_at(cell)


# ---------------------------------------------------------------- docking links

func is_docked() -> bool:
	return not docked_links.is_empty()


func get_dock_links() -> Array:
	return docked_links


func add_dock_link(link: Dictionary) -> void:
	var remote = link.get("remote_platform", null)
	if remote == null or remote == self:
		return
	remove_dock_links_with(remote)
	docked_links.append(link)
	wire_layer.changed.emit()
	main_grid.changed.emit()


func remove_dock_links_with(remote_platform) -> void:
	var changed := false
	for i in range(docked_links.size() - 1, -1, -1):
		if docked_links[i].get("remote_platform", null) == remote_platform:
			docked_links.remove_at(i)
			changed = true
	if changed:
		wire_layer.changed.emit()
		main_grid.changed.emit()


func clear_dock_links() -> void:
	if docked_links.is_empty():
		return
	docked_links.clear()
	wire_layer.changed.emit()
	main_grid.changed.emit()


## Returns remote cells touching 'cell' across any active docked seam.
## Each item: {"platform": PlatformModel, "cell": Vector2i}.
func get_seam_neighbor_cells(cell: Vector2i) -> Array:
	var out: Array = []
	for link in docked_links:
		var remote = link.get("remote_platform", null)
		if remote == null:
			continue
		for pair in link.get("seam_pairs", []):
			if pair["local_cell"] == cell:
				out.append({"platform": remote, "cell": pair["remote_cell"]})
	return out


## BFS returning all platforms connected to 'self' (including 'self') via active docking links.
func get_docked_cluster() -> Array:
	var out: Array = [self]
	var stack: Array = [self]
	while not stack.is_empty():
		var cur = stack.pop_back()
		for link in cur.docked_links:
			var remote = link.get("remote_platform", null)
			if remote != null and not out.has(remote):
				out.append(remote)
				stack.append(remote)
	return out


## True if any platform in the docked cluster is static (e.g. a station).
func cluster_has_static() -> bool:
	for p in get_docked_cluster():
		if p.is_static:
			return true
	return false
