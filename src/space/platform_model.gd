extends RefCounted
## Pure data for one platform: the main module layer (GridModel), the wire
## layer below it (WireLayer), and active cross-platform docking links (V0.5).
## ZERO Node/rendering dependencies.

const GridModel = preload("res://src/grid/grid_model.gd")
const WireLayer = preload("res://src/grid/wire_layer.gd")
const InventoryModel = preload("res://src/inventory/inventory_model.gd")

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


func _init(p_width: int = 5, p_height: int = 7) -> void:
	width = p_width
	height = p_height
	world_inventory = InventoryModel.new(0)
	main_grid = world_inventory.add_inventory("main", width, height)
	wire_layer = WireLayer.new(width, height)


## Builds a platform from a preset id in the registry (e.g. "starter_shuttle").
## Returns null if the preset is unknown. Problems are reported in
## registry.load_errors.
static func from_preset(registry, preset_id: String):
	var preset: Dictionary = registry.get_preset(preset_id)
	if preset.is_empty():
		return null
	var size: Dictionary = preset.get("platform", {})
	var p = (load("res://src/space/platform_model.gd") as GDScript).new(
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
