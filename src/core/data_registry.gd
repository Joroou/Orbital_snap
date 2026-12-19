extends RefCounted
## Loads every JSON file from res://data/ into fast dictionaries, then lets
## mod_loader.gd override/extend them. Also builds runtime GridEntry objects
## (pure data) from definitions. No Node/rendering dependencies.
##
## Usage:
##   var reg = DataRegistry.new()
##   reg.load_all()
##   var laser = reg.create_entry("laser_t1")

const TetrisShape = preload("res://src/grid/tetris_shape.gd")
const GridEntry = preload("res://src/grid/grid_entry.gd")
const InventoryModel = preload("res://src/inventory/inventory_model.gd")
const ModLoader = preload("res://src/core/mod_loader.gd")

## Path (relative to the data root) -> kind of content in that file.
## mod_loader.gd uses the same table to find files inside mod folders.
const DATA_FILES := {
	"modules/core_modules.json": "modules",
	"modules/factory_modules.json": "modules",
	"items/items.json": "items",
	"recipes/item_on_item.json": "item_on_item",
	"recipes/crafting.json": "crafting",
	"ships/presets.json": "presets",
}

var data_root: String = "res://data"

## id -> definition Dictionary
var _modules: Dictionary = {}
var _items: Dictionary = {}
## "tool|target" -> recipe Dictionary
var _item_recipes: Dictionary = {}
var _crafting: Array = []
var _presets: Dictionary = {}

## Human-readable problems found while loading (empty when everything is fine).
var load_errors: Array[String] = []
var mod_loader = null


func _init(p_data_root: String = "res://data") -> void:
	data_root = p_data_root


## Loads the base game data, then applies mods. Returns true if no errors.
func load_all(apply_mods: bool = true) -> bool:
	_modules.clear()
	_items.clear()
	_item_recipes.clear()
	_crafting.clear()
	_presets.clear()
	load_errors.clear()
	for rel_path in DATA_FILES.keys():
		merge_file("%s/%s" % [data_root, rel_path], DATA_FILES[rel_path])
	if apply_mods:
		mod_loader = ModLoader.new()
		mod_loader.apply_mods(self)
	return load_errors.is_empty()


## Parses one JSON file and merges it into the registry (same ids override).
## Called for base files and by mod_loader.gd for mod files.
func merge_file(path: String, kind: String) -> bool:
	if not FileAccess.file_exists(path):
		_error("Missing data file: %s" % path)
		return false
	var text := FileAccess.get_file_as_string(path)
	var json := JSON.new()
	if json.parse(text) != OK:
		_error("JSON error in %s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		return false
	if typeof(json.data) != TYPE_DICTIONARY:
		_error("Root of %s must be an object" % path)
		return false
	var root: Dictionary = json.data
	match kind:
		"modules":
			_merge_defs(_modules, root.get("modules", {}), path)
		"items":
			_merge_defs(_items, root.get("items", {}), path)
		"presets":
			_merge_defs(_presets, root.get("presets", {}), path)
		"item_on_item":
			for r in root.get("recipes", []):
				if typeof(r) == TYPE_DICTIONARY and r.has("tool") and r.has("target") and r.has("result"):
					_item_recipes["%s|%s" % [r["tool"], r["target"]]] = r
				else:
					_error("Bad item_on_item recipe in %s" % path)
		"crafting":
			_crafting.append_array(root.get("recipes", []))
		_:
			_error("Unknown data kind '%s' for %s" % [kind, path])
			return false
	return true


func _merge_defs(target: Dictionary, source, path: String) -> void:
	if typeof(source) != TYPE_DICTIONARY:
		_error("Expected an object of definitions in %s" % path)
		return
	for id in source.keys():
		var d = source[id]
		if typeof(d) != TYPE_DICTIONARY:
			_error("Definition '%s' in %s must be an object" % [id, path])
			continue
		if target.has(id):
			target[id].merge(d, true)
		else:
			target[id] = d.duplicate(true)


# ---------------------------------------------------------------- queries

func has_def(id: String) -> bool:
	return _modules.has(id) or _items.has(id)


## "module", "item" or "" when unknown.
func get_kind(id: String) -> String:
	if _modules.has(id):
		return "module"
	if _items.has(id):
		return "item"
	return ""


func get_def(id: String) -> Dictionary:
	if _modules.has(id):
		return _modules[id]
	if _items.has(id):
		return _items[id]
	return {}


func get_module_ids() -> Array:
	return _modules.keys()


func get_item_ids() -> Array:
	return _items.keys()


func get_preset_ids() -> Array:
	return _presets.keys()


func get_preset(id: String) -> Dictionary:
	return _presets.get(id, {})


## Item-on-item recipe for dropping 'tool_id' onto 'target_id', or {}.
func find_item_recipe(tool_id: String, target_id: String) -> Dictionary:
	return _item_recipes.get("%s|%s" % [tool_id, target_id], {})


func get_crafting_recipes() -> Array:
	return _crafting


# ---------------------------------------------------------------- factories

## Builds a runtime entry (with its own empty inventories) from a definition.
## Returns null for unknown ids or invalid shapes.
func create_entry(id: String):
	var def := get_def(id)
	if def.is_empty():
		_error("Unknown definition id '%s'" % id)
		return null
	var rows: Array = def.get("shape", [])
	if rows.is_empty():
		_error("Definition '%s' has no shape" % id)
		return null
	var entry = GridEntry.new(id, TetrisShape.from_rows(rows))
	entry.kind = get_kind(id)
	entry.display_name = String(def.get("display_name", id))
	entry.description = String(def.get("description", ""))
	entry.color = Color.from_string(String(def.get("color", "#ffffff")), Color.WHITE)
	entry.tags = Array(def.get("tags", [])).duplicate()
	entry.layer = String(def.get("layer", "main"))
	entry.def = def
	if def.has("energy_capacity"):
		entry.state["energy"] = clampf(float(def.get("initial_energy", 0.0)), 0.0, float(def["energy_capacity"]))
	var invs: Dictionary = def.get("inventories", {})
	if not invs.is_empty():
		var model = InventoryModel.new(entry.uid)
		for inv_name in invs.keys():
			var cfg: Dictionary = invs[inv_name]
			if cfg.has("layout"):
				model.add_shaped_inventory(String(inv_name), Array(cfg["layout"]),
						Array(cfg.get("allow_tags", [])), Array(cfg.get("deny_tags", [])))
			else:
				model.add_inventory(String(inv_name), int(cfg.get("width", 1)), int(cfg.get("height", 1)),
						Array(cfg.get("allow_tags", [])), Array(cfg.get("deny_tags", [])))
		entry.inventory = model
	return entry


## Builds an entry from a preset spec {id, x, y, inventory:{name:[spec,...]}}.
## Nested specs are created and placed recursively. Placement failures are
## recorded in load_errors and the offending child is skipped.
func create_entry_from_spec(spec: Dictionary):
	var entry = create_entry(String(spec.get("id", "")))
	if entry == null:
		return null
	var contents: Dictionary = spec.get("inventory", {})
	for inv_name in contents.keys():
		if entry.inventory == null or not entry.inventory.has_inventory(String(inv_name)):
			_error("'%s' has no inventory '%s'" % [entry.def_id, inv_name])
			continue
		for child_spec in contents[inv_name]:
			# Bulk fill: {"fill": "wire_basic", "count": 30} auto-places up to 'count' copies.
			if child_spec.has("fill"):
				_fill_inventory(entry, String(inv_name), String(child_spec["fill"]), int(child_spec.get("count", 1)))
				continue
			var child = create_entry_from_spec(child_spec)
			if child == null:
				continue
			var pos := Vector2i(int(child_spec.get("x", 0)), int(child_spec.get("y", 0)))
			if not entry.inventory.place(String(inv_name), child, pos):
				_error("Preset: cannot place '%s' at %s in '%s'" % [child.def_id, pos, entry.def_id])
	return entry


func _fill_inventory(holder, inv_name: String, id: String, count: int) -> void:
	for i in maxi(count, 0):
		var child = create_entry(id)
		if child == null:
			return
		if not holder.inventory.auto_place(inv_name, child):
			_error("Preset: no room to fill '%s' x%d in '%s' (placed %d)" % [id, count, holder.def_id, i])
			return


func _error(msg: String) -> void:
	load_errors.append(msg)
	push_warning("DataRegistry: " + msg)
