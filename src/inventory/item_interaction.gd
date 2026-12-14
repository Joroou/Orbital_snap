extends RefCounted
## Pure logic: Item-on-Item resolution (design rule F-10).
##
## The player holds item A (the tool) and drops it onto an occupied cell of
## item B (the target). If the recipe table has "A|B":
##   1. B is removed from its inventory,
##   2. A returns to the cell it was picked from (its origin),
##   3. the result item(s) C spawn in the free cell(s) nearest to B's old spot.
## The operation is atomic: if A cannot return or C does not fit, everything is
## rolled back and the drop is rejected with a reason code.
##
## Contract: the held tool is NOT inside any grid while resolving, and the
## caller restores the tool's original orientation before calling resolve()
## (the origin position was recorded with that orientation).
## ZERO Node/UI dependencies.

## Emitted after a successful resolve.
signal resolved(tool_entry, target_entry, results: Array)

## Any object providing find_item_recipe(tool_id, target_id) -> Dictionary and
## create_entry(id) -> GridEntry (normally a DataRegistry).
var registry = null


func _init(p_registry = null) -> void:
	registry = p_registry


## Recipe for dropping tool onto target, or {} (only items can interact).
func get_recipe(tool_entry, target_entry) -> Dictionary:
	if registry == null or tool_entry == null or target_entry == null:
		return {}
	if tool_entry.kind != "item" or target_entry.kind != "item":
		return {}
	return registry.find_item_recipe(tool_entry.def_id, target_entry.def_id)


## The item that a drop of 'tool_entry' at drop_pos would interact with, or null.
## Used both by resolve() and by the UI to preview the drop.
## Cursor priority: when cursor_cell is valid (>= 0), the object directly under
## the cursor is checked FIRST; if a recipe exists for (tool, that object) it wins,
## whatever other objects the rest of the tool's footprint overlaps.
## Fallback (no cursor, or no recipe under the cursor): the single object under
## the whole footprint, if it has a recipe.
func find_target(model, inv_name: String, tool_entry, drop_pos: Vector2i,
		cursor_cell: Vector2i = Vector2i(-1, -1)):
	var grid = model.get_grid(inv_name)
	if grid == null or tool_entry == null or tool_entry.shape == null:
		return null
	if cursor_cell.x >= 0 and cursor_cell.y >= 0:
		var under = grid.get_entry_at(cursor_cell)
		if under != null and under != tool_entry and not get_recipe(tool_entry, under).is_empty():
			return under
	for c in tool_entry.get_cells_at(drop_pos):
		if not grid.in_bounds(c):
			return null
	var blockers: Array = grid.get_blockers(tool_entry, drop_pos)
	if blockers.size() != 1:
		return null
	var target = blockers[0]
	if get_recipe(tool_entry, target).is_empty():
		return null
	return target


## Tries the interaction. Returns:
##   { "ok": bool, "reason": String, "target": entry|null, "results": Array }
## reasons: unknown_inventory, tool_not_held, no_recipe, origin_blocked,
## no_space, bad_recipe.
## origin_orientation (optional, GridEntry.save_orientation()): the tool is
## restored to it before returning to its origin, so a tool rotated with Q/E/F
## while dragging still fits back where it came from.
func resolve(model, inv_name: String, tool_entry, drop_pos: Vector2i,
		origin_model, origin_name: String, origin_pos: Vector2i, origin_orientation: Dictionary = {},
		cursor_cell: Vector2i = Vector2i(-1, -1)) -> Dictionary:
	var out := {"ok": false, "reason": "", "target": null, "results": []}
	var grid = model.get_grid(inv_name)
	var origin_grid = origin_model.get_grid(origin_name) if origin_model != null else null
	if grid == null or origin_grid == null:
		out["reason"] = "unknown_inventory"
		return out
	if model.find_entry(tool_entry) != "" or origin_model.find_entry(tool_entry) != "":
		out["reason"] = "tool_not_held"
		return out
	var target = find_target(model, inv_name, tool_entry, drop_pos, cursor_cell)
	if target == null:
		out["reason"] = "no_recipe"
		return out
	var recipe: Dictionary = get_recipe(tool_entry, target)
	var result_id := String(recipe.get("result", ""))
	var count := maxi(int(recipe.get("result_count", 1)), 1)
	if result_id == "":
		out["reason"] = "bad_recipe"
		return out
	var target_pos: Vector2i = target.origin

	# 1) remove B
	model.remove(inv_name, target)

	if not origin_orientation.is_empty():
		tool_entry.restore_orientation(origin_orientation)

	# 2) return A to its origin (or the nearest free spot there)
	var back_pos := origin_pos
	if not origin_model.can_place(origin_name, tool_entry, back_pos):
		back_pos = origin_grid.find_nearest_free_position(tool_entry, origin_pos)
	if back_pos.x < 0 or not origin_model.place(origin_name, tool_entry, back_pos):
		model.place(inv_name, target, target_pos)
		out["reason"] = "origin_blocked"
		return out

	# 3) spawn C next to B's old position
	var spawned: Array = []
	var failed := false
	for i in count:
		var r = registry.create_entry(result_id)
		if r == null:
			failed = true
			break
		var p: Vector2i = grid.find_nearest_free_position(r, target_pos)
		if p.x < 0 or not model.place(inv_name, r, p):
			failed = true
			break
		spawned.append(r)
	if failed:
		for r in spawned:
			model.remove(inv_name, r)
		origin_model.remove(origin_name, tool_entry)
		model.place(inv_name, target, target_pos)
		out["reason"] = "no_space"
		return out

	out["ok"] = true
	out["target"] = target
	out["results"] = spawned
	resolved.emit(tool_entry, target, spawned)
	return out
