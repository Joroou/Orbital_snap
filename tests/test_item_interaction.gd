extends "res://tests/test_case.gd"
## ItemInteraction: drop item A on occupied item B -> recipe -> B removed,
## A returns to its origin, result C spawns in the nearest free cell.

const InventoryModel = preload("res://src/inventory/inventory_model.gd")
const ItemInteraction = preload("res://src/inventory/item_interaction.gd")
const DataRegistry = preload("res://src/core/data_registry.gd")


## Tiny registry stand-in so a test can force oversized results.
class FakeRegistry extends RefCounted:
	var recipes: Dictionary = {}
	var factory: Callable

	func find_item_recipe(tool_id: String, target_id: String) -> Dictionary:
		return recipes.get("%s|%s" % [tool_id, target_id], {})

	func create_entry(id: String):
		return factory.call(id)


var reg = null
var ii = null


func before_each() -> void:
	reg = DataRegistry.new()
	reg.load_all(false)
	ii = ItemInteraction.new(reg)


## Picks the entry up (removes it from its grid) like the UI does on drag start.
func pick(model, inv_name: String, entry) -> Vector2i:
	var pos: Vector2i = entry.origin
	model.remove(inv_name, entry)
	return pos


func test_registry_has_recipe() -> void:
	check(reg.load_errors.is_empty(), "registry loaded cleanly: %s" % str(reg.load_errors))
	var r: Dictionary = reg.find_item_recipe("crowbar", "trash_pile")
	check_eq(r.get("result", ""), "scrap", "crowbar + trash_pile -> scrap")
	check(reg.find_item_recipe("trash_pile", "crowbar").is_empty(), "recipes are directional")


func test_crowbar_on_trash_makes_scrap() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", trash, Vector2i(0, 0))
	m.place("main", crowbar, Vector2i(4, 0))
	var origin: Vector2i = pick(m, "main", crowbar)
	var res: Dictionary = ii.resolve(m, "main", crowbar, Vector2i(1, 0), m, "main", origin)
	check(res["ok"], "resolved (reason: %s)" % res["reason"])
	check(not m.get_grid("main").has_entry(trash), "trash pile removed")
	check(m.get_grid("main").has_entry(crowbar), "crowbar returned to the grid")
	check_eq(crowbar.origin, Vector2i(4, 0), "crowbar back at its origin")
	check_eq(res["results"].size(), 1, "one result")
	var scrap = res["results"][0]
	check_eq(scrap.def_id, "scrap", "result is scrap")
	check_eq(scrap.origin, Vector2i(0, 0), "scrap in the nearest free cell to the old pile")
	check(m.get_grid("main").has_entry(scrap), "scrap is stored")


func test_resolved_signal() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", trash, Vector2i(2, 2))
	var seen := [0]
	ii.resolved.connect(func(_a, _b, _r): seen[0] += 1)
	ii.resolve(m, "main", crowbar, Vector2i(2, 2), m, "main", Vector2i(0, 0))
	check_eq(seen[0], 1, "signal emitted once")


func test_no_recipe_changes_nothing() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var scrap = reg.create_entry("scrap")
	var trash = reg.create_entry("trash_pile")
	m.place("main", trash, Vector2i(0, 0))
	var res: Dictionary = ii.resolve(m, "main", scrap, Vector2i(0, 0), m, "main", Vector2i(4, 4))
	check(not res["ok"], "scrap on trash has no recipe")
	check_eq(res["reason"], "no_recipe", "reason")
	check(m.get_grid("main").has_entry(trash), "trash untouched")
	check(not m.get_grid("main").has_entry(scrap), "tool still held")


func test_modules_never_interact() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var battery = reg.create_entry("battery_t1")
	var autopilot = reg.create_entry("pilot_t1")
	m.place("main", battery, Vector2i(0, 0))
	check(ii.get_recipe(autopilot, battery).is_empty(), "modules have no recipes")


func test_target_must_be_single() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var t1 = reg.create_entry("trash_pile")
	var t2 = reg.create_entry("trash_pile")
	m.place("main", t1, Vector2i(0, 0))
	m.place("main", t2, Vector2i(2, 0))
	var crowbar = reg.create_entry("crowbar")
	crowbar.rotate_cw()  # 3x1 lying across both piles
	check(ii.find_target(m, "main", crowbar, Vector2i(0, 0)) == null, "two blockers -> no target")
	check(ii.find_target(m, "main", crowbar, Vector2i(0, 3)) == null, "free cells -> no target")


func test_origin_in_other_inventory() -> void:
	var world = InventoryModel.new()
	world.add_inventory("main", 5, 7)
	var bag = InventoryModel.new()
	bag.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	world.place("main", trash, Vector2i(1, 1))
	bag.place("main", crowbar, Vector2i(2, 2))
	var origin: Vector2i = pick(bag, "main", crowbar)
	var res: Dictionary = ii.resolve(world, "main", crowbar, Vector2i(1, 1), bag, "main", origin)
	check(res["ok"], "resolved across inventories")
	check(bag.get_grid("main").has_entry(crowbar), "crowbar went back to its own inventory")
	check_eq(crowbar.origin, Vector2i(2, 2), "origin kept")
	check(world.get_grid("main").has_entry(res["results"][0]), "scrap spawned where the pile was")


func test_origin_taken_uses_nearest_free() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	var blocker = reg.create_entry("scrap")
	m.place("main", trash, Vector2i(0, 0))
	m.place("main", blocker, Vector2i(4, 0))  # sits on the crowbar's old cell
	var res: Dictionary = ii.resolve(m, "main", crowbar, Vector2i(0, 0), m, "main", Vector2i(4, 0))
	check(res["ok"], "still resolved")
	check(m.get_grid("main").has_entry(crowbar), "crowbar placed somewhere free")
	check(crowbar.origin != Vector2i(4, 0), "not on the occupied origin")


func test_no_space_rolls_back() -> void:
	var fake := FakeRegistry.new()
	fake.recipes["crowbar|trash_pile"] = {"tool": "crowbar", "target": "trash_pile", "result": "huge"}
	var mk := func(id: String):
		if id == "huge":
			return make_entry(["XXX", "XXX", "XXX"], [], "item", "huge")
		return null
	fake.factory = mk
	var sim = ItemInteraction.new(fake)
	var m = InventoryModel.new()
	m.add_inventory("main", 3, 3)
	var trash = make_entry(["XX", "XX"], [], "item", "trash_pile")
	var crowbar = make_entry(["X"], [], "item", "crowbar")
	m.place("main", trash, Vector2i(0, 0))
	# a free 1x1 cell exists but the 3x3 result cannot fit while another item stays
	var other = make_entry(["X"], [], "item", "other")
	m.place("main", other, Vector2i(2, 2))
	var res: Dictionary = sim.resolve(m, "main", crowbar, Vector2i(0, 0), m, "main", Vector2i(2, 0))
	check(not res["ok"], "rejected")
	check_eq(res["reason"], "no_space", "reason")
	check(m.get_grid("main").has_entry(trash), "trash pile restored")
	check_eq(trash.origin, Vector2i(0, 0), "trash at its old position")
	check(not m.get_grid("main").has_entry(crowbar), "tool is held again")
	check_eq(m.get_entries("main").size(), 2, "no stray entries")


func test_tool_must_not_be_in_a_grid() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", trash, Vector2i(0, 0))
	m.place("main", crowbar, Vector2i(4, 0))
	var res: Dictionary = ii.resolve(m, "main", crowbar, Vector2i(0, 0), m, "main", Vector2i(4, 0))
	check_eq(res["reason"], "tool_not_held", "reason")
