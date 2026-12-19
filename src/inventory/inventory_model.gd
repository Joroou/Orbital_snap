extends RefCounted
## Pure data: unified Tetris inventory. One model per module/container; it can
## own several NAMED inventories (e.g. "main"), each backed by a GridModel.
## ZERO Node/UI dependencies. inventory_window.gd only reads it.
##
## Rules enforced here (data-driven via each inventory's tag lists):
##  - deny_tags : an entry having any of these tags is refused
##                (containers use ["container"] -> no container-in-container).
##  - allow_tags: if non-empty, an entry must have at least one of these tags
##                (laser uses ["ore"]).
##  - an entry can never be placed into its own inventory, directly or deeply.
## Moving a full container keeps its own InventoryModel intact (no unpacking).

const GridModel = preload("res://src/grid/grid_model.gd")

## Emitted when any named inventory changes.
signal changed(inventory_name: String)

## uid of the GridEntry that owns this model (0 = standalone/test).
var owner_uid: int = 0
## name -> { "grid": GridModel, "allow": Array, "deny": Array }
var _slots: Dictionary = {}


func _init(p_owner_uid: int = 0) -> void:
	owner_uid = p_owner_uid


func add_inventory(inv_name: String, w: int, h: int, allow_tags: Array = [], deny_tags: Array = []) -> GridModel:
	var grid := GridModel.new(w, h)
	# Callable stores the object id, not a strong ref -> no RefCounted cycle.
	grid.placement_filter = Callable(self, "_grid_filter").bind(inv_name)
	grid.changed.connect(_on_grid_changed.bind(inv_name))
	_slots[inv_name] = {"grid": grid, "allow": allow_tags.duplicate(), "deny": deny_tags.duplicate()}
	return grid


func has_inventory(inv_name: String) -> bool:
	return _slots.has(inv_name)


func get_names() -> Array:
	return _slots.keys()


func get_grid(inv_name: String) -> GridModel:
	if not _slots.has(inv_name):
		return null
	return _slots[inv_name]["grid"]


func get_entries(inv_name: String) -> Array:
	var g := get_grid(inv_name)
	return [] if g == null else g.get_entries()


## Returns "" when placement is allowed, otherwise a short reason code:
## invalid_entry, unknown_inventory, self_nesting, denied_tag, not_allowed_tag,
## out_of_bounds, occupied.
func get_reject_reason(inv_name: String, entry, pos: Vector2i, ignore = null) -> String:
	var rule := _rule_reason(inv_name, entry)
	if rule != "":
		return rule
	var grid: GridModel = _slots[inv_name]["grid"]
	for c in entry.get_cells_at(pos):
		if not grid.in_bounds(c):
			return "out_of_bounds"
	if not grid.fits(entry, pos, ignore):
		return "occupied"
	return ""


func can_place(inv_name: String, entry, pos: Vector2i, ignore = null) -> bool:
	return get_reject_reason(inv_name, entry, pos, ignore) == ""


func place(inv_name: String, entry, pos: Vector2i) -> bool:
	if not _slots.has(inv_name):
		return false
	return _slots[inv_name]["grid"].place(entry, pos)


## Places at the first free position (row-major). False if nothing fits.
func auto_place(inv_name: String, entry) -> bool:
	if not _slots.has(inv_name):
		return false
	var grid: GridModel = _slots[inv_name]["grid"]
	var p := grid.find_first_free_position(entry)
	if p.x < 0:
		return false
	return grid.place(entry, p)


func remove(inv_name: String, entry) -> bool:
	if not _slots.has(inv_name):
		return false
	return _slots[inv_name]["grid"].remove(entry)


## Moves an entry inside one inventory (uses the entry's current shape).
func move(inv_name: String, entry, pos: Vector2i) -> bool:
	if not _slots.has(inv_name):
		return false
	return _slots[inv_name]["grid"].move(entry, pos)


## Name of the inventory that holds this entry, or "".
func find_entry(entry) -> String:
	for n in _slots.keys():
		if _slots[n]["grid"].has_entry(entry):
			return n
	return ""


## Moves an entry (with its own inventory contents untouched) into another
## inventory/model. Atomic: on failure the entry stays where it was.
func transfer(entry, from_name: String, to_model, to_name: String, pos: Vector2i) -> bool:
	if not _slots.has(from_name) or to_model == null:
		return false
	var from_grid: GridModel = _slots[from_name]["grid"]
	if not from_grid.has_entry(entry):
		return false
	if to_model == self and to_name == from_name:
		return move(from_name, entry, pos)
	if to_model.get_reject_reason(to_name, entry, pos) != "":
		return false
	var old_pos: Vector2i = entry.origin
	from_grid.remove(entry)
	if to_model.place(to_name, entry, pos):
		return true
	from_grid.place(entry, old_pos)
	return false


## --- Dropping an entry ONTO an object (without opening its inventory) ---

## The single object under the footprint of 'entry' dropped at 'pos' inside
## inventory 'inv_name' that owns an inventory, or null. Used by the UI to
## preview/perform "store into object". Null if the footprint leaves the grid,
## overlaps several objects, or the only blocker has no inventory.
func find_storage_target(inv_name: String, entry, pos: Vector2i):
	var grid = get_grid(inv_name)
	if grid == null or entry == null or entry.shape == null:
		return null
	for c in entry.get_cells_at(pos):
		if not grid.in_bounds(c):
			return null
	var blockers: Array = grid.get_blockers(entry, pos)
	if blockers.size() != 1:
		return null
	var target = blockers[0]
	if target == entry or not target.has_inventory():
		return null
	return target


## Where would 'entry' go if stored into THIS model (the first named inventory,
## "main" first, that accepts it by tag/nesting rules AND has a free spot)?
## Returns {"ok": bool, "inv": String, "pos": Vector2i, "reason": String}.
## Reasons: no_inventory, invalid_entry, self_nesting, denied_tag,
## not_allowed_tag (the rule of the first inventory), target_full (the rules
## allow it but there is no free space in any accepting inventory).
func find_store_slot(entry) -> Dictionary:
	var out := {"ok": false, "inv": "", "pos": Vector2i(-1, -1), "reason": "no_inventory"}
	if _slots.is_empty():
		return out
	var names: Array = _slots.keys()
	if names.has("main"):
		names.erase("main")
		names.push_front("main")
	var first_rule := ""
	var accepted_somewhere := false
	for n in names:
		var rule := _rule_reason(n, entry)
		if rule != "":
			if first_rule == "":
				first_rule = rule
			continue
		accepted_somewhere = true
		var p: Vector2i = _slots[n]["grid"].find_first_free_position(entry)
		if p.x >= 0:
			out["ok"] = true
			out["inv"] = n
			out["pos"] = p
			out["reason"] = ""
			return out
	out["reason"] = "target_full" if accepted_somewhere else first_rule
	return out


func can_store(entry) -> bool:
	return find_store_slot(entry)["ok"]


## Stores the entry into the first accepting inventory with free space.
## The entry must not be inside any grid. Same result dictionary as
## find_store_slot(); on failure nothing changes.
func store(entry) -> Dictionary:
	var slot := find_store_slot(entry)
	if not slot["ok"]:
		return slot
	if not place(slot["inv"], entry, slot["pos"]):
		slot["ok"] = false
		slot["reason"] = "target_full"
	return slot


## True if an entry with this uid is stored here or in any nested inventory.
func contains_uid_recursive(uid: int) -> bool:
	for n in _slots.keys():
		for e in _slots[n]["grid"].get_entries():
			if e.uid == uid:
				return true
			if e.inventory != null and e.inventory.contains_uid_recursive(uid):
				return true
	return false


## Tag/nesting rules only (no geometry). Returns "" if the entry is acceptable.
func _rule_reason(inv_name: String, entry) -> String:
	if entry == null or entry.shape == null:
		return "invalid_entry"
	if not _slots.has(inv_name):
		return "unknown_inventory"
	if owner_uid != 0:
		if entry.uid == owner_uid:
			return "self_nesting"
		if entry.inventory != null and entry.inventory.contains_uid_recursive(owner_uid):
			return "self_nesting"
	var slot: Dictionary = _slots[inv_name]
	for t in slot["deny"]:
		if entry.tags.has(t):
			return "denied_tag"
	var allow: Array = slot["allow"]
	if not allow.is_empty():
		var ok := false
		for t in allow:
			if entry.tags.has(t):
				ok = true
				break
		if not ok:
			return "not_allowed_tag"
	return ""


## Target of GridModel.placement_filter (inv_name is bound last).
func _grid_filter(entry, _pos: Vector2i, inv_name: String) -> bool:
	return _rule_reason(inv_name, entry) == ""


func _on_grid_changed(inv_name: String) -> void:
	changed.emit(inv_name)

func add_shaped_inventory(inv_name: String, layout_rows: Array, allow_tags: Array = [], deny_tags: Array = []) -> GridModel:
	var grid := GridModel.new(1, 1)
	grid.set_valid_cells_from_rows(layout_rows)
	grid.placement_filter = Callable(self, "_grid_filter").bind(inv_name)
	grid.changed.connect(_on_grid_changed.bind(inv_name))
	_slots[inv_name] = {"grid": grid, "allow": allow_tags.duplicate(), "deny": deny_tags.duplicate()}
	return grid
