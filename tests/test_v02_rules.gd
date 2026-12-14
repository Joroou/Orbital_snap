extends "res://tests/test_case.gd"
## V0.2 rules: wire_box nesting, starter preset contents and the
## Item-on-Item cursor-priority bugfix.

const InventoryModel = preload("res://src/inventory/inventory_model.gd")
const ItemInteraction = preload("res://src/inventory/item_interaction.gd")
const DataRegistry = preload("res://src/core/data_registry.gd")
const PlatformModel = preload("res://src/space/platform_model.gd")

var reg = null
var ii = null


func before_each() -> void:
	reg = DataRegistry.new()
	reg.load_all(false)
	ii = ItemInteraction.new(reg)


# ---------------------------------------------------------------- wire_box

func test_wire_box_definition() -> void:
	var box = reg.create_entry("wire_box")
	check(box != null, "wire_box exists")
	check(box.has_tag("wire_box"), "has tag wire_box")
	check(not box.has_tag("container"), "is NOT a container")
	check_eq(box.shape.width, 1, "external width")
	check_eq(box.shape.height, 1, "external height")
	check(box.has_inventory(), "has an inventory")
	check_eq(box.inventory.get_grid("main").width, 7, "internal width 7")
	check_eq(box.inventory.get_grid("main").height, 7, "internal height 7")


func test_wire_box_fits_inside_container() -> void:
	var container = reg.create_entry("container_3x3")
	var box = reg.create_entry("wire_box")
	check(container.inventory.find_store_slot(box)["ok"], "container accepts wire_box")
	check(container.inventory.store(box)["ok"], "stored")
	check_eq(container.inventory.find_entry(box), "main", "box is inside the container")


func test_container_in_container_still_denied() -> void:
	var a = reg.create_entry("container_3x3")
	var b = reg.create_entry("container_3x3")
	check_eq(a.inventory.get_reject_reason("main", b, Vector2i(0, 0)), "denied_tag", "container in container")
	check_eq(a.inventory.find_store_slot(b)["reason"], "denied_tag", "store reports the same reason")


func test_wire_box_accepts_only_wires() -> void:
	var box = reg.create_entry("wire_box")
	check(box.inventory.store(reg.create_entry("wire_basic"))["ok"], "wire accepted")
	check_eq(box.inventory.get_reject_reason("main", reg.create_entry("ore"), Vector2i(1, 1)),
			"not_allowed_tag", "ore refused")
	check_eq(box.inventory.get_reject_reason("main", reg.create_entry("battery_t1"), Vector2i(1, 1)),
			"not_allowed_tag", "module refused")
	check_eq(box.inventory.get_reject_reason("main", reg.create_entry("container_3x3"), Vector2i(1, 1)),
			"not_allowed_tag", "container refused")
	check_eq(box.inventory.get_reject_reason("main", reg.create_entry("wire_box"), Vector2i(1, 1)),
			"not_allowed_tag", "another wire_box refused")


func test_wire_box_capacity_is_49_wires() -> void:
	var box = reg.create_entry("wire_box")
	var n := 0
	while box.inventory.store(reg.create_entry("wire_basic"))["ok"]:
		n += 1
		if n > 100:
			break
	check_eq(n, 49, "7x7 wires fit")
	check_eq(box.inventory.find_store_slot(reg.create_entry("wire_basic"))["reason"], "target_full", "then it is full")


func test_no_self_nesting_through_wire_box() -> void:
	var container = reg.create_entry("container_3x3")
	var box = reg.create_entry("wire_box")
	container.inventory.store(box)
	check_eq(box.inventory.find_store_slot(container)["reason"], "self_nesting", "container inside its own box")
	check_eq(box.inventory.find_store_slot(box)["reason"], "self_nesting", "box inside itself")


func test_full_container_with_box_moves_without_unpacking() -> void:
	var container = reg.create_entry("container_3x3")
	var box = reg.create_entry("wire_box")
	box.inventory.store(reg.create_entry("wire_basic"))
	container.inventory.store(box)
	var world = InventoryModel.new()
	world.add_inventory("main", 5, 9)
	check(world.place("main", container, Vector2i(0, 0)), "container placed in the world")
	check(world.remove("main", container) and world.place("main", container, Vector2i(2, 3)), "container moved")
	check_eq(container.inventory.get_entries("main").size(), 1, "box still inside")
	check_eq(box.inventory.get_entries("main").size(), 1, "wire still inside the box")


# ---------------------------------------------------------------- preset

func test_starter_preset_has_prefilled_wire_box() -> void:
	var p = PlatformModel.from_preset(reg, "starter_shuttle")
	check(p != null, "preset builds")
	check(reg.load_errors.is_empty(), "no load errors: %s" % str(reg.load_errors))
	check_eq(p.width, 5, "platform width")
	check_eq(p.height, 9, "platform height")
	var container = p.main_grid.get_entry_at(Vector2i(0, 0))
	check(container != null and container.def_id == "container_3x3", "starter container at 0,0")
	var box = null
	for e in container.inventory.get_entries("main"):
		if e.def_id == "wire_box":
			box = e
	check(box != null, "wire_box is inside the starter container")
	if box != null:
		check(box.inventory.get_entries("main").size() >= 30, "plenty of wires in the box")
		for w in box.inventory.get_entries("main"):
			if w.def_id != "wire_basic":
				check(false, "only wires inside the box")
				break


# ---------------------------------------------------------------- cursor priority

## Layout: trash_pile (2x2) at 0,0; scrap at 2,0; crowbar lying across both.
func cursor_setup() -> Dictionary:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var scrap = reg.create_entry("scrap")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", trash, Vector2i(0, 0))
	m.place("main", scrap, Vector2i(2, 0))
	m.place("main", crowbar, Vector2i(4, 2))
	return {"m": m, "trash": trash, "scrap": scrap, "crowbar": crowbar}


func test_cursor_priority_picks_object_under_cursor() -> void:
	var s := cursor_setup()
	var m = s["m"]
	var crowbar = s["crowbar"]
	var orient: Dictionary = crowbar.save_orientation()
	var origin: Vector2i = crowbar.origin
	m.remove("main", crowbar)
	crowbar.rotate_cw()  # 3x1: cells (1,0),(2,0),(3,0) when dropped at 1,0
	check(ii.find_target(m, "main", crowbar, Vector2i(1, 0)) == null, "without a cursor two blockers -> no target")
	check(ii.find_target(m, "main", crowbar, Vector2i(1, 0), Vector2i(1, 0)) == s["trash"],
			"cursor on the pile -> pile is the target")
	check(ii.find_target(m, "main", crowbar, Vector2i(1, 0), Vector2i(2, 0)) == null,
			"cursor on scrap (no recipe) -> no target")
	var res: Dictionary = ii.resolve(m, "main", crowbar, Vector2i(1, 0), m, "main", origin, orient, Vector2i(1, 0))
	check(res["ok"], "resolved (reason: %s)" % res["reason"])
	check(not m.get_grid("main").has_entry(s["trash"]), "pile removed")
	check(m.get_grid("main").has_entry(s["scrap"]), "unrelated neighbour untouched")
	check_eq(crowbar.origin, origin, "crowbar back at its origin")
	check_eq(res["results"].size(), 1, "one scrap spawned")


func test_cursor_priority_ignores_unrelated_overlap_on_other_side() -> void:
	var s := cursor_setup()
	var m = s["m"]
	var crowbar = s["crowbar"]
	m.remove("main", crowbar)
	crowbar.rotate_cw()
	# Tool cells (0,0),(1,0),(2,0): trash at 0,0..1,1 and scrap at 2,0; cursor on the pile cell (0,0)
	check(ii.find_target(m, "main", crowbar, Vector2i(0, 0), Vector2i(0, 0)) == s["trash"], "cursor at the left end")
	check(ii.find_target(m, "main", crowbar, Vector2i(-1, 0), Vector2i(1, 0)) == s["trash"],
			"tool hanging out of the grid still hits the pile under the cursor")


func test_cursor_over_empty_cell_falls_back_to_footprint() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var trash = reg.create_entry("trash_pile")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", trash, Vector2i(0, 0))
	m.remove("main", crowbar)
	# crowbar 1x3 at (1,1): cells (1,1),(1,2),(1,3); only (1,1) overlaps the pile; cursor on a free cell
	check(ii.find_target(m, "main", crowbar, Vector2i(1, 1), Vector2i(1, 3)) == trash,
			"single blocker still found via the footprint")
	check(ii.find_target(m, "main", crowbar, Vector2i(3, 3), Vector2i(3, 3)) == null, "nothing under the tool")


func test_cursor_on_non_item_module_gives_no_target() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var battery = reg.create_entry("battery_t1")
	var crowbar = reg.create_entry("crowbar")
	m.place("main", battery, Vector2i(0, 0))
	check(ii.find_target(m, "main", crowbar, Vector2i(0, 0), Vector2i(0, 0)) == null, "modules never interact")
