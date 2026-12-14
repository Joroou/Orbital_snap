extends "res://tests/test_case.gd"
## InventoryModel: named inventories, nesting filters, moving full containers.

const InventoryModel = preload("res://src/inventory/inventory_model.gd")


## Container entry (tag "container") owning a 5x7 "main" inventory.
func make_container():
	var c = make_entry(["XXX", "XXX", "XXX"], ["module", "container"])
	c.inventory = InventoryModel.new(c.uid)
	c.inventory.add_inventory("main", 5, 7, [], ["container"])
	return c


## Laser entry whose "main" inventory accepts only "ore".
func make_laser():
	var l = make_entry(["XXX", ".X."], ["module", "laser"])
	l.inventory = InventoryModel.new(l.uid)
	l.inventory.add_inventory("main", 3, 2, ["ore"], [])
	return l


func test_named_inventories() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	m.add_inventory("output", 2, 2)
	check(m.has_inventory("main") and m.has_inventory("output"), "both exist")
	check(not m.has_inventory("missing"), "unknown name")
	var a = make_entry(["XX"], ["item"], "item")
	check(m.place("main", a, Vector2i(0, 0)), "placed in main")
	check_eq(m.find_entry(a), "main", "found in main")
	check_eq(m.get_entries("output").size(), 0, "output untouched")
	check(not m.place("missing", make_entry(["X"]), Vector2i(0, 0)), "unknown inventory refuses")


func test_container_in_container_forbidden() -> void:
	var outer = make_container()
	var inner = make_container()
	check_eq(outer.inventory.get_reject_reason("main", inner, Vector2i(0, 0)), "denied_tag", "reason")
	check(not outer.inventory.place("main", inner, Vector2i(0, 0)), "container refused")
	check_eq(outer.inventory.get_entries("main").size(), 0, "nothing stored")


func test_container_accepts_modules_and_items() -> void:
	var c = make_container()
	var laser = make_laser()
	var crowbar = make_entry(["X", "X", "X"], ["tool"], "item")
	check(c.inventory.place("main", laser, Vector2i(0, 0)), "laser module fits")
	check(c.inventory.place("main", crowbar, Vector2i(4, 0)), "crowbar fits")
	check_eq(c.inventory.get_entries("main").size(), 2, "two entries")


func test_laser_allows_only_ore() -> void:
	var laser = make_laser()
	var ore = make_entry(["X"], ["ore", "resource"], "item")
	var scrap = make_entry(["X"], ["scrap"], "item")
	check(laser.inventory.place("main", ore, Vector2i(0, 0)), "ore accepted")
	check_eq(laser.inventory.get_reject_reason("main", scrap, Vector2i(1, 0)), "not_allowed_tag", "scrap reason")
	check(not laser.inventory.place("main", scrap, Vector2i(1, 0)), "scrap refused")


func test_geometry_reasons() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 3, 3)
	var a = make_entry(["XX", "XX"])
	m.place("main", a, Vector2i(0, 0))
	check_eq(m.get_reject_reason("main", make_entry(["X"]), Vector2i(1, 1)), "occupied", "occupied")
	check_eq(m.get_reject_reason("main", make_entry(["XX"]), Vector2i(2, 2)), "out_of_bounds", "bounds")
	check_eq(m.get_reject_reason("main", make_entry(["X"]), Vector2i(2, 2)), "", "free cell")


func test_no_self_nesting() -> void:
	var c = make_container()
	# a container-like entry without the container tag must still not enter itself
	c.tags = ["module"]
	check_eq(c.inventory.get_reject_reason("main", c, Vector2i(0, 0)), "self_nesting", "into itself")


func test_move_full_container_between_inventories() -> void:
	var ship = InventoryModel.new()
	ship.add_inventory("main", 5, 7)
	var c = make_container()
	var laser = make_laser()
	check(c.inventory.place("main", laser, Vector2i(0, 0)), "fill container")
	check(ship.place("main", c, Vector2i(0, 0)), "container stored in a free inventory")
	var other = InventoryModel.new()
	other.add_inventory("main", 5, 7)
	check(ship.transfer(c, "main", other, "main", Vector2i(1, 1)), "transfer succeeded")
	check_eq(ship.get_entries("main").size(), 0, "left the source")
	check(other.get_grid("main").has_entry(c), "arrived in the target")
	check_eq(c.inventory.get_entries("main").size(), 1, "contents kept (not unpacked)")
	check(c.inventory.get_grid("main").has_entry(laser), "laser still inside")


func test_transfer_failure_is_atomic() -> void:
	var src = InventoryModel.new()
	src.add_inventory("main", 5, 7)
	var dst = InventoryModel.new()
	dst.add_inventory("main", 2, 2)
	var e = make_entry(["XXX"])
	src.place("main", e, Vector2i(1, 2))
	check(not src.transfer(e, "main", dst, "main", Vector2i(0, 0)), "does not fit")
	check(src.get_grid("main").has_entry(e), "still in the source")
	check_eq(e.origin, Vector2i(1, 2), "origin unchanged")


func test_transfer_to_denying_inventory_is_refused() -> void:
	var ship = InventoryModel.new()
	ship.add_inventory("main", 5, 7)
	var big = make_container()
	var small = make_container()
	ship.place("main", small, Vector2i(0, 0))
	check(not ship.transfer(small, "main", big.inventory, "main", Vector2i(0, 0)), "container into container refused")
	check(ship.get_grid("main").has_entry(small), "stays in place")


func test_transfer_within_same_inventory_moves() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 5, 7)
	var e = make_entry(["XX"])
	m.place("main", e, Vector2i(0, 0))
	check(m.transfer(e, "main", m, "main", Vector2i(3, 6)), "moved")
	check_eq(e.origin, Vector2i(3, 6), "new origin")


func test_changed_signal_carries_name() -> void:
	var m = InventoryModel.new()
	m.add_inventory("main", 3, 3)
	var seen: Array = []
	m.changed.connect(func(n): seen.append(n))
	m.place("main", make_entry(["X"]), Vector2i(0, 0))
	check_eq(seen, ["main"], "signal with inventory name")


# ---- store into an object without opening it ----

func test_find_storage_target() -> void:
	var world = InventoryModel.new()
	world.add_inventory("main", 5, 9)
	var c = make_container()
	var plain = make_entry(["XX"], ["module"])
	world.place("main", c, Vector2i(0, 0))
	world.place("main", plain, Vector2i(3, 0))
	var item = make_entry(["X"], ["item"], "item")
	check(world.find_storage_target("main", item, Vector2i(1, 1)) == c, "container under the item")
	check(world.find_storage_target("main", item, Vector2i(3, 0)) == null, "object without inventory")
	check(world.find_storage_target("main", item, Vector2i(0, 5)) == null, "empty cell")
	var wide = make_entry(["XXXX"], ["item"], "item")
	check(world.find_storage_target("main", wide, Vector2i(0, 0)) == null, "footprint over two objects")
	check(world.find_storage_target("main", item, Vector2i(9, 9)) == null, "out of bounds")


func test_store_into_container() -> void:
	var c = make_container()
	var item = make_entry(["XX"], ["item"], "item")
	var r: Dictionary = c.inventory.store(item)
	check(r["ok"], "stored")
	check_eq(r["inv"], "main", "into main")
	check(c.inventory.get_grid("main").has_entry(item), "item is inside")


func test_store_refused_by_tag_rules() -> void:
	var c = make_container()
	var other = make_container()
	var r: Dictionary = c.inventory.store(other)
	check(not r["ok"], "container into container refused")
	check_eq(r["reason"], "denied_tag", "reason denied_tag")
	var laser = make_laser()
	var scrap = make_entry(["X"], ["scrap"], "item")
	var r2: Dictionary = laser.inventory.store(scrap)
	check_eq(r2["reason"], "not_allowed_tag", "laser rejects non-ore")
	var ore = make_entry(["X"], ["ore"], "item")
	check(laser.inventory.store(ore)["ok"], "laser accepts ore")


func test_store_refused_when_full() -> void:
	var laser = make_laser()
	# fill the 3x2 hopper with single ore cells
	for i in 6:
		check(laser.inventory.store(make_entry(["X"], ["ore"], "item"))["ok"], "fill %d" % i)
	var extra = make_entry(["X"], ["ore"], "item")
	var r: Dictionary = laser.inventory.store(extra)
	check(not r["ok"], "no free space")
	check_eq(r["reason"], "target_full", "reason target_full")
	check_eq(laser.inventory.get_entries("main").size(), 6, "nothing changed")


func test_store_refused_when_shape_does_not_fit() -> void:
	var c = make_container()
	var huge = make_entry(["XXXXXXXX"], ["item"], "item")  # 8 wide > 5
	check_eq(c.inventory.store(huge)["reason"], "target_full", "too big for any free spot")


func test_store_no_self_nesting() -> void:
	var c = make_container()
	c.tags = ["module"]
	check_eq(c.inventory.store(c)["reason"], "self_nesting", "cannot store into itself")


func test_store_without_inventory() -> void:
	var m = InventoryModel.new()
	check_eq(m.find_store_slot(make_entry(["X"]))["reason"], "no_inventory", "model without inventories")
