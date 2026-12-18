extends RefCounted
## Pure logic: crafting/smelting loop for production machines (V0.6).
##
## A machine is any module with a "production" dictionary in JSON:
##   "production": { "station": "smelter"|"fabricator", "auto_recipe": bool }
##
## Cycle:
##   1. If previous cycle left pending outputs (output inventory was full), retry
##      delivering them without starting a new cycle.
##   2. If idle: pick recipe (auto-match first eligible recipe for smelters, or
##      use entry.state["recipe_id"] for fabricators). Verify input items exist
##      and output inventory has room.
##   3. Deduct cycle power cost once via PowerNetwork and consume input items.
##   4. Advance progress by dt; on completion create output items in "output".

const STATUS_IDLE := "idle"
const STATUS_NO_RECIPE := "no_recipe"
const STATUS_NO_INPUT := "no_input"
const STATUS_NO_POWER := "no_power"
const STATUS_OUTPUT_FULL := "output_full"
const STATUS_WORKING := "working"
const TIME_EPSILON := 1e-6

var registry = null
var power = null


func _init(p_registry = null, p_power = null) -> void:
	registry = p_registry
	power = p_power


static func is_machine(entry) -> bool:
	return entry != null and entry.def.has("production")


static func get_station(entry) -> String:
	if entry == null:
		return ""
	return String(entry.def.get("production", {}).get("station", ""))


static func is_auto_recipe(entry) -> bool:
	if entry == null:
		return false
	return bool(entry.def.get("production", {}).get("auto_recipe", false))


static func get_status(entry) -> String:
	if entry == null:
		return STATUS_IDLE
	return String(entry.state.get("prod_status", STATUS_IDLE))


static func get_progress(entry) -> float:
	if entry == null:
		return 0.0
	return float(entry.state.get("prod_progress", 0.0))


func tick(platform, dt: float) -> void:
	if platform == null or registry == null:
		return
	for e in platform.main_grid.get_entries():
		if is_machine(e):
			tick_machine(platform, e, dt)


func tick_machine(platform, machine, dt: float) -> void:
	if machine.inventory == null:
		return
	if not machine.inventory.has_inventory("input") or not machine.inventory.has_inventory("output"):
		return

	# Retry pending outputs before starting a new cycle.
	if _has_pending_outputs(machine):
		_deliver_pending(machine)
		if _has_pending_outputs(machine):
			machine.state["prod_status"] = STATUS_OUTPUT_FULL
			return

	# Start a new cycle if idle.
	if not bool(machine.state.get("prod_active", false)):
		var recipe := _select_recipe(machine)
		if recipe.is_empty():
			if not is_auto_recipe(machine) and String(machine.state.get("recipe_id", "")) == "":
				machine.state["prod_status"] = STATUS_NO_RECIPE
			else:
				machine.state["prod_status"] = STATUS_NO_INPUT
			return
		if not _can_fit_outputs(machine, recipe):
			machine.state["prod_status"] = STATUS_OUTPUT_FULL
			return
		var cost: float = float(recipe.get("power_consumption", 5.0))
		if power == null or not power.try_consume_energy(platform, machine, cost):
			machine.state["prod_status"] = STATUS_NO_POWER
			return
		if not _consume_inputs(machine, recipe):
			machine.state["prod_status"] = STATUS_NO_INPUT
			return
		machine.state["prod_active"] = true
		machine.state["prod_recipe_id"] = String(recipe.get("id", ""))
		machine.state["prod_duration"] = float(recipe.get("duration", 10.0))
		machine.state["prod_progress"] = 0.0
		machine.state["prod_outputs"] = Array(recipe.get("outputs", [])).duplicate(true)

	# Advance active cycle.
	var duration: float = maxf(float(machine.state.get("prod_duration", 10.0)), 0.1)
	var progress: float = get_progress(machine) + dt
	machine.state["prod_progress"] = progress
	machine.state["prod_status"] = STATUS_WORKING

	if progress + TIME_EPSILON >= duration:
		machine.state["prod_active"] = false
		machine.state["prod_progress"] = 0.0
		machine.state["pending_outputs"] = _expand_outputs(machine.state.get("prod_outputs", []))
		_deliver_pending(machine)
		if _has_pending_outputs(machine):
			machine.state["prod_status"] = STATUS_OUTPUT_FULL
		else:
			machine.state["prod_status"] = STATUS_IDLE


func _find_recipe_by_id(station: String, recipe_id: String) -> Dictionary:
	for r in registry.get_crafting_recipes():
		if String(r.get("station", "")) == station and String(r.get("id", "")) == recipe_id:
			return r
	return {}


func _select_recipe(machine) -> Dictionary:
	var station := get_station(machine)
	if not is_auto_recipe(machine):
		var chosen := String(machine.state.get("recipe_id", ""))
		if chosen == "":
			return {}
		var r := _find_recipe_by_id(station, chosen)
		if not r.is_empty() and _has_inputs(machine, r):
			return r
		return {}

	# Auto-recipe (smelter): prioritize recipes matching the earliest item in "input".
	var input_entries: Array = machine.inventory.get_entries("input")
	if input_entries.is_empty():
		return {}
	var station_recipes: Array = []
	for r in registry.get_crafting_recipes():
		if String(r.get("station", "")) == station:
			station_recipes.append(r)

	for item in input_entries:
		for r in station_recipes:
			if _recipe_uses_item(r, item.def_id) and _has_inputs(machine, r):
				return r
	return {}


func _recipe_uses_item(recipe: Dictionary, item_id: String) -> bool:
	for req in recipe.get("inputs", []):
		if String(req.get("item", "")) == item_id:
			return true
	return false


func _has_inputs(machine, recipe: Dictionary) -> bool:
	var counts := {}
	for e in machine.inventory.get_entries("input"):
		counts[e.def_id] = int(counts.get(e.def_id, 0)) + 1
	for req in recipe.get("inputs", []):
		var id := String(req.get("item", ""))
		var need := maxi(int(req.get("count", 1)), 1)
		if int(counts.get(id, 0)) < need:
			return false
	return true


func _consume_inputs(machine, recipe: Dictionary) -> bool:
	if not _has_inputs(machine, recipe):
		return false
	for req in recipe.get("inputs", []):
		var id := String(req.get("item", ""))
		var need := maxi(int(req.get("count", 1)), 1)
		var removed := 0
		for e in machine.inventory.get_entries("input").duplicate():
			if e.def_id == id:
				machine.inventory.remove("input", e)
				removed += 1
				if removed >= need:
					break
	return true


func _can_fit_outputs(machine, recipe: Dictionary) -> bool:
	var g = machine.inventory.get_grid("output")
	if g == null:
		return false
	var free_cells := 0
	for y in g.height:
		for x in g.width:
			if g.get_entry_at(Vector2i(x, y)) == null:
				free_cells += 1
	var need := 0
	for out_spec in recipe.get("outputs", []):
		need += maxi(int(out_spec.get("count", 1)), 1)
	return free_cells >= need


func _expand_outputs(raw_outputs: Array) -> Array:
	var list: Array = []
	for spec in raw_outputs:
		if typeof(spec) != TYPE_DICTIONARY:
			continue
		var id := String(spec.get("item", ""))
		var cnt := maxi(int(spec.get("count", 1)), 1)
		for _i in cnt:
			list.append(id)
	return list


func _has_pending_outputs(machine) -> bool:
	var pending: Array = machine.state.get("pending_outputs", [])
	return not pending.is_empty()


func _deliver_pending(machine) -> void:
	var pending: Array = machine.state.get("pending_outputs", [])
	while not pending.is_empty():
		var item_id := String(pending[0])
		var item = registry.create_entry(item_id)
		if item == null:
			pending.pop_front()
			continue
		if not machine.inventory.auto_place("output", item):
			return
		pending.pop_front()
