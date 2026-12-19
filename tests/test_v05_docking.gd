extends "res://tests/test_case.gd"
## V0.5 docking: pure geometry, seam pairs, SAT path check, cross-platform
## PowerNetwork & AdjacencyRules, and static cluster movement blocking.

const DataRegistry = preload("res://src/core/data_registry.gd")
const PlatformModel = preload("res://src/space/platform_model.gd")
const DockingModel = preload("res://src/space/docking_model.gd")
const PowerNetwork = preload("res://src/simulation/power_network.gd")
const AdjacencyRules = preload("res://src/simulation/adjacency_rules.gd")

var reg = null


func before_each() -> void:
	reg = DataRegistry.new()
	reg.load_all(false)


func _link_platforms(a, port_a, b, port_b) -> void:
	var dir_a := DockingModel.port_dir(port_a.rot)
	var dir_b := DockingModel.port_dir(port_b.rot)
	var pairs := DockingModel.compute_seam_pairs(
			Vector2i(a.width, a.height), port_a.origin, dir_a,
			Vector2i(b.width, b.height), port_b.origin, dir_b)
	var pa: Array = []
	var pb: Array = []
	for item in pairs:
		pa.append({"local_cell": item["cell_a"], "remote_cell": item["cell_b"]})
		pb.append({"local_cell": item["cell_b"], "remote_cell": item["cell_a"]})
	a.add_dock_link({
		"local_cell": port_a.origin, "local_dir": dir_a,
		"remote_platform": b, "remote_cell": port_b.origin, "remote_dir": dir_b,
		"seam_pairs": pa, "local_port": port_a, "remote_port": port_b,
	})
	b.add_dock_link({
		"local_cell": port_b.origin, "local_dir": dir_b,
		"remote_platform": a, "remote_cell": port_a.origin, "remote_dir": dir_a,
		"seam_pairs": pb, "local_port": port_b, "remote_port": port_a,
	})


func test_docking_port_defined_and_in_presets() -> void:
	var dp = reg.create_entry("docking_port_t1")
	check(dp != null, "docking_port_t1 exists")
	check(dp.has_tag("docking_port"), "has tag docking_port")
	check_eq(DockingModel.get_port_range_cells(dp), 1.0, "default range is 1 cell")
	var p = PlatformModel.from_preset(reg, "starter_shuttle")
	check(p != null, "starter_shuttle builds")
	if p == null:
		return
	var c = p.main_grid.get_entry_at(Vector2i(0, 0))
	var found := 0
	for e in c.inventory.get_entries("main"):
		if e.def_id == "docking_port_t1":
			found += 1
	check_eq(found, 1, "starter_shuttle has one docking port in container")


func test_port_dir_rotates_clockwise() -> void:
	check_eq(DockingModel.port_dir(0), Vector2i.UP, "rot 0 -> UP")
	check_eq(DockingModel.port_dir(1), Vector2i.RIGHT, "rot 1 -> RIGHT")
	check_eq(DockingModel.port_dir(2), Vector2i.DOWN, "rot 2 -> DOWN")
	check_eq(DockingModel.port_dir(3), Vector2i.LEFT, "rot 3 -> LEFT")


func test_is_port_on_edge() -> void:
	var p = PlatformModel.new(5, 9)
	var dp = reg.create_entry("docking_port_t1")
	dp.rotate_cw() # RIGHT
	p.place_entry(dp, Vector2i(4, 4))
	check(DockingModel.is_port_on_edge(p, dp), "right edge facing right is valid")
	p.main_grid.remove(dp)
	dp.rotate_cw() # DOWN
	p.place_entry(dp, Vector2i(4, 4))
	check(not DockingModel.is_port_on_edge(p, dp), "right edge facing down is not open space")
	p.main_grid.remove(dp)
	dp.rotate_ccw() # RIGHT
	p.place_entry(dp, Vector2i(2, 4))
	check(not DockingModel.is_port_on_edge(p, dp), "interior cell is not valid")


func test_seam_pairs_flush_unrotated() -> void:
	var pairs := DockingModel.compute_seam_pairs(
			Vector2i(5, 9), Vector2i(4, 5), Vector2i.RIGHT,
			Vector2i(5, 9), Vector2i(0, 5), Vector2i.LEFT)
	check_eq(pairs.size(), 9, "all 9 edge rows pair up")


func test_seam_pairs_rotated_180() -> void:
	var pairs := DockingModel.compute_seam_pairs(
			Vector2i(5, 9), Vector2i(4, 5), Vector2i.RIGHT,
			Vector2i(5, 9), Vector2i(4, 5), Vector2i.RIGHT)
	check_eq(pairs.size(), 7, "rotated 180 leaves 7 overlapping seam rows")


func test_compute_dock_transform_exact_contact() -> void:
	var res := DockingModel.compute_dock_transform(
			Vector2.ZERO, 0.0, Vector2i(5, 9), Vector2i(4, 5), Vector2i.RIGHT,
			Vector2i(5, 9), Vector2i(0, 5), Vector2i.LEFT, 32.0)
	check(res["position"].is_equal_approx(Vector2(160.0, 0.0)), "B center is 5 cells (160px) right of A")
	check(is_zero_approx(float(res["rotation"])), "relative rotation is 0")


func test_sat_flush_edge_does_not_overlap() -> void:
	var size := Vector2(5, 9) * 32.0
	check(not DockingModel.rects_overlap_sat(Vector2.ZERO, 0.0, size, Vector2(160.0, 0.0), 0.0, size),
			"flush edge-to-edge platforms do not overlap")
	check(DockingModel.rects_overlap_sat(Vector2.ZERO, 0.0, size, Vector2(100.0, 0.0), 0.0, size),
			"penetrating platforms overlap")
	check(DockingModel.path_intersects_obb(Vector2(-200.0, 0.0), 0.0, Vector2(160.0, 0.0), 0.0, size,
			Vector2.ZERO, 0.0, size), "path through obstacle hull is blocked")


func test_cross_platform_power_network_and_cut() -> void:
	var a = PlatformModel.new(5, 9)
	var b = PlatformModel.new(5, 9)
	var pa = reg.create_entry("docking_port_t1")
	pa.rotate_cw() # RIGHT
	var pb = reg.create_entry("docking_port_t1")
	pb.rotate_ccw() # LEFT
	a.place_entry(pa, Vector2i(4, 5))
	b.place_entry(pb, Vector2i(0, 5))
	_link_platforms(a, pa, b, pb)

	# Wire seam at row 1 (far away from docking port at row 5)
	a.wire_layer.place(Vector2i(4, 1))
	b.wire_layer.place(Vector2i(0, 1))
	var bat = reg.create_entry("battery_t1")
	var laser = reg.create_entry("laser_t1")
	a.place_entry(bat, Vector2i(4, 1))
	b.place_entry(laser, Vector2i(0, 1))

	var net := PowerNetwork.new()
	check_eq(net.get_connected_batteries(b, laser).size(), 1, "laser sees battery across seam wire")
	check(net.try_consume_energy(b, laser, 5.0), "laser consumes from remote battery")
	check_eq(PowerNetwork.get_energy(bat), 95.0, "remote battery drained by 5")

	# Cut seam wire on A -> network disconnects
	a.wire_layer.set_enabled(Vector2i(4, 1), false)
	check_eq(net.get_connected_batteries(b, laser).size(), 0, "disabled seam wire breaks cross-platform network")


func test_cross_platform_adjacency_across_seam() -> void:
	var a = PlatformModel.new(5, 9)
	var b = PlatformModel.new(5, 9)
	var pa = reg.create_entry("docking_port_t1")
	pa.rotate_cw()
	var pb = reg.create_entry("docking_port_t1")
	pb.rotate_ccw()
	a.place_entry(pa, Vector2i(4, 5))
	b.place_entry(pb, Vector2i(0, 5))
	_link_platforms(a, pa, b, pb)

	var tank = reg.create_entry("fuel_tank_t1")
	var thr = reg.create_entry("thruster_t1")
	a.place_entry(tank, Vector2i(2, 0)) # occupies x=2..4, y=0..2
	b.place_entry(thr, Vector2i(0, 0))  # occupies x=0, y=0..1

	var adj := AdjacencyRules.new()
	check(adj.is_satisfied(b, thr), "thruster on B sees fuel tank on A across seam")
	a.remove_dock_links_with(b)
	b.remove_dock_links_with(a)
	check(not adj.is_satisfied(b, thr), "undocking removes cross-platform adjacency")


func test_cluster_has_static() -> void:
	var a = PlatformModel.new(5, 9)
	var b = PlatformModel.new(5, 9)
	var pa = reg.create_entry("docking_port_t1")
	pa.rotate_cw()
	var pb = reg.create_entry("docking_port_t1")
	pb.rotate_ccw()
	a.place_entry(pa, Vector2i(4, 5))
	b.place_entry(pb, Vector2i(0, 5))
	_link_platforms(a, pa, b, pb)

	check(not a.cluster_has_static(), "two movable ships can move together")
	b.is_static = true
	check(a.cluster_has_static(), "docked to static station blocks cluster movement")
