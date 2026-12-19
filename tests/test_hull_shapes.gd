extends "res://tests/test_case.gd"

const PlatformModel = preload("res://src/space/platform_model.gd")
const InventoryModel = preload("res://src/inventory/inventory_model.gd")
const FlightModel = preload("res://src/space/flight_model.gd")
const DockingModel = preload("res://src/space/docking_model.gd")


func test_layout_loading_and_cutout_blocking() -> void:
	var p = PlatformModel.from_layout([
		"X.X",
		"XXX",
		"X.X",
	])
	check_eq(p.get_hull_count(), 7, "H-shape has 7 cells")
	check(p.is_hull_cell(Vector2i(0, 0)), "top-left exists")
	check(not p.is_hull_cell(Vector2i(1, 0)), "top cutout is empty")
	check(p.is_hull_cell(Vector2i(1, 1)), "center bridge exists")
	check(not p.is_hull_cell(Vector2i(1, 2)), "bottom cutout is empty")

	var e_bad = make_entry(["X"], ["module"])
	check(not p.place_entry(e_bad, Vector2i(1, 0)), "cannot place module in cutout")
	check(not p.wire_layer.place(Vector2i(1, 0)), "cannot place wire in cutout")

	var e_ok = make_entry(["X"], ["module"])
	check(p.place_entry(e_ok, Vector2i(1, 1)), "can place module on bridge")
	check(p.wire_layer.place(Vector2i(1, 1)), "can place wire on bridge")


func test_expand_negative_coords() -> void:
	var p = PlatformModel.single_cell()
	check_eq(p.get_hull_count(), 1, "starts with 1 cell")
	check(not p.can_add_hull_cell(Vector2i(0, 0)), "cannot add over existing cell")
	check(not p.can_add_hull_cell(Vector2i(-1, -1)), "cannot attach diagonally only")
	check(p.can_add_hull_cell(Vector2i(-1, 0)), "can attach left (-X)")
	check(p.add_hull_cell(Vector2i(-1, 0)), "add -X succeeds")
	check(p.add_hull_cell(Vector2i(-1, -1)), "add -Y next to -X succeeds")
	check_eq(p.get_hull_count(), 3, "now 3 cells")
	check_eq(p.get_bounds(), Rect2i(-1, -1, 2, 2), "bounds includes negative coords")

	var e = make_entry(["X"], ["module"])
	check(p.place_entry(e, Vector2i(-1, -1)), "module placed at negative cell")
	check(p.wire_layer.place(Vector2i(-1, -1)), "wire placed at negative cell")


func test_remove_block_reasons() -> void:
	var p = PlatformModel.single_cell()
	check_eq(p.get_hull_remove_block_reason(Vector2i(0, 0)), "last_cell", "cannot remove last cell")
	check_eq(p.get_hull_remove_block_reason(Vector2i(5, 5)), "no_hull", "non-hull cell rejected")

	# Line of 3 cells: (0,0)-(1,0)-(2,0). Removing middle splits it.
	check(p.add_hull_cell(Vector2i(1, 0)), "add (1,0)")
	check(p.add_hull_cell(Vector2i(2, 0)), "add (2,0)")
	check_eq(p.get_hull_remove_block_reason(Vector2i(1, 0)), "splits_platform", "bridge cell blocked")
	check(not p.remove_hull_cell(Vector2i(1, 0)), "cannot remove bridge cell")

	var mod = make_entry(["X"], ["module"])
	check(p.place_entry(mod, Vector2i(0, 0)), "place module at (0,0)")
	check_eq(p.get_hull_remove_block_reason(Vector2i(0, 0)), "has_module", "module blocks removal")

	check(p.wire_layer.place(Vector2i(2, 0)), "place wire at (2,0)")
	check_eq(p.get_hull_remove_block_reason(Vector2i(2, 0)), "has_wire", "wire blocks removal")

	check(p.wire_layer.remove(Vector2i(2, 0)), "remove wire")
	check_eq(p.get_hull_remove_block_reason(Vector2i(2, 0)), "", "empty end cell removable")
	check(p.remove_hull_cell(Vector2i(2, 0)), "remove end cell succeeds")
	check_eq(p.get_hull_count(), 2, "2 cells remain")


func test_greedy_meshing_rects() -> void:
	var p = PlatformModel.from_layout([
		"XX..XX",
		"XXXXXX",
		"XX..XX",
	])
	var rects: Array[Rect2i] = p.get_collision_rects()
	var area := 0
	for r in rects:
		area += r.size.x * r.size.y
	check_eq(area, p.get_hull_count(), "sum of rect areas equals hull count")
	check(rects.size() < p.get_hull_count(), "greedy meshing merges cells")


func test_nozzle_and_port_in_cutout() -> void:
	var p = PlatformModel.from_layout([
		"XXX",
		"X.X",
		"XXX",
	])
	# Inside the cutout (1, 1) is open space
	check(FlightModel.nozzle_in_open_space(Vector2i(1, 1), p), "nozzle in hollow cutout is open space")
	check(not FlightModel.nozzle_in_open_space(Vector2i(0, 0), p), "nozzle inside hull is blocked")

	var port = make_entry(["X"], ["module", "docking_port"])
	port.rot = 2 # facing DOWN toward (1, 1)
	check(p.place_entry(port, Vector2i(1, 0)), "place port above cutout")
	check(DockingModel.is_port_on_edge(p, port), "port facing cutout counts as on edge")


func test_shapes_overlap_in_bay() -> void:
	var station = PlatformModel.from_layout([
		"XX...XX",
		"XX...XX",
		"XXXXXXX",
	])
	var shuttle = PlatformModel.single_cell()
	var cell_size := 32.0
	# Station center is (3.5, 1.5); bay center (3, 0) is at local (-0.5, -1.5) -> +1 cell up-left
	var bay_world := Vector2((3.5 - 3.5) * cell_size, (0.5 - 1.5) * cell_size)
	check(not DockingModel.shapes_overlap_sat(
			Vector2.ZERO, 0.0, station.get_collision_rects(), station.get_bounds(),
			bay_world, 0.0, shuttle.get_collision_rects(), shuttle.get_bounds(),
			cell_size), "shuttle fits inside empty bay without collision")

	var wall_world := Vector2((0.5 - 3.5) * cell_size, (0.5 - 1.5) * cell_size)
	check(DockingModel.shapes_overlap_sat(
			Vector2.ZERO, 0.0, station.get_collision_rects(), station.get_bounds(),
			wall_world, 0.0, shuttle.get_collision_rects(), shuttle.get_bounds(),
			cell_size), "shuttle collides with real hull wall")


func test_dock_transform_with_negative_bounds() -> void:
	var a = PlatformModel.single_cell()
	a.add_hull_cell(Vector2i(-1, 0)) # bounds: (-1, 0, 2, 1), center (0.0, 0.5)
	var b = PlatformModel.single_cell() # bounds: (0, 0, 1, 1), center (0.5, 0.5)
	# Dock b's RIGHT face onto a's LEFT face at (-1, 0) -> b lands at (-2, 0)
	var t := DockingModel.compute_dock_transform_bounds(
			Vector2.ZERO, 0.0, a.get_bounds(), Vector2i(-1, 0), Vector2i.LEFT,
			b.get_bounds(), Vector2i(0, 0), Vector2i.RIGHT, 32.0)
	check(t["position"].is_equal_approx(Vector2(-48.0, 0.0)), "negative-bounds dock position is exact")


func test_shaped_inventory() -> void:
	var inv := InventoryModel.new(0)
	inv.add_shaped_inventory("main", [
		"X.X",
		"XXX",
	])
	var item = make_entry(["X"], ["resource"], "item")
	check(not inv.place("main", item, Vector2i(1, 0)), "cannot place in shaped inventory hole")
	check(inv.place("main", item, Vector2i(1, 1)), "can place on valid shaped inventory cell")
