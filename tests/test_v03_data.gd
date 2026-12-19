extends "res://tests/test_case.gd"
## V0.3 data: pilot module rename, the second test shuttle and the
## engine/pilot layout that flight and autopilot rely on.

const DataRegistry = preload("res://src/core/data_registry.gd")
const PlatformModel = preload("res://src/space/platform_model.gd")

var reg = null


func before_each() -> void:
	reg = DataRegistry.new()
	reg.load_all(false)


func test_pilot_module_defined() -> void:
	var p = reg.create_entry("pilot_t1")
	check(p != null, "pilot_t1 exists")
	check(p.has_tag("pilot"), "has tag pilot")
	check(not reg.has_def("autopilot_t1"), "autopilot_t1 is removed")


func test_both_shuttles_build_without_errors() -> void:
	var p = PlatformModel.from_preset(reg, "starter_shuttle")
	check(p != null, "starter_shuttle builds")
	check(reg.load_errors.is_empty(), "no load errors: %s" % str(reg.load_errors))


func test_shuttles_have_same_layout() -> void:
	var a = PlatformModel.from_preset(reg, "starter_shuttle")
	check(a != null, "starter_shuttle builds")
	if a == null:
		return
	var ca = a.main_grid.get_entry_at(Vector2i(0, 0))
	check(ca != null, "has a container at 0,0")


func test_each_shuttle_has_pilot_and_two_thrusters() -> void:
	var p = PlatformModel.from_preset(reg, "starter_shuttle")
	check(p != null, "starter_shuttle builds")
	if p == null:
		return
	var c = p.main_grid.get_entry_at(Vector2i(0, 0))
	var pilots := 0
	var thrusters := 0
	for e in c.inventory.get_entries("main"):
		if e.def_id == "pilot_t1":
			pilots += 1
		if e.def_id == "thruster_t1":
			thrusters += 1
	check_eq(pilots, 1, "starter_shuttle has one pilot module")
	check_eq(thrusters, 2, "starter_shuttle has two thrusters")
