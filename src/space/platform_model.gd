extends RefCounted
## Pure data for one platform: the main module layer (GridModel) plus the wire
## layer below it (WireLayer). V0.1 has a single static starter platform; no
## physics, flight or docking. ZERO Node/rendering dependencies.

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
	for spec in preset.get("world", []):
		var entry = registry.create_entry_from_spec(spec)
		if entry == null:
			continue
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
