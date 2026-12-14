extends "res://tests/test_case.gd"
## GridModel (collisions, placement/removal) and WireLayer.

const GridModel = preload("res://src/grid/grid_model.gd")
const WireLayer = preload("res://src/grid/wire_layer.gd")


func test_place_inside_bounds() -> void:
	var g = GridModel.new(5, 7)
	var e = make_entry(["XXX", "XXX", "XXX"])
	check(g.place(e, Vector2i(0, 0)), "3x3 fits at origin")
	check(g.has_entry(e), "entry registered")
	check(g.get_entry_at(Vector2i(2, 2)) == e, "cell (2,2) occupied")
	check(g.is_cell_free(Vector2i(3, 0)), "neighbour cell free")


func test_out_of_bounds_rejected() -> void:
	var g = GridModel.new(5, 7)
	var e = make_entry(["XXX", "XXX", "XXX"])
	check(not g.place(e, Vector2i(3, 0)), "sticks out on the right")
	check(not g.place(e, Vector2i(0, 5)), "sticks out at the bottom")
	check(not g.place(e, Vector2i(-1, 0)), "negative origin")
	check_eq(g.get_entry_count(), 0, "nothing placed")


func test_overlap_rejected() -> void:
	var g = GridModel.new(5, 7)
	var a = make_entry(["XX", "XX"])
	var b = make_entry(["XX", "XX"])
	check(g.place(a, Vector2i(0, 0)), "first placed")
	check(not g.place(b, Vector2i(1, 1)), "overlapping corner rejected")
	check(g.place(b, Vector2i(2, 0)), "adjacent is fine")


func test_non_rect_shapes_interlock() -> void:
	var g = GridModel.new(5, 7)
	var t = make_entry(["XXX", ".X."])
	var dot = make_entry(["X"])
	check(g.place(t, Vector2i(0, 0)), "T placed")
	check(g.place(dot, Vector2i(0, 1)), "1x1 fits in the T's empty corner")
	var dot2 = make_entry(["X"])
	check(not g.place(dot2, Vector2i(1, 1)), "T stem blocks the cell")


func test_remove_frees_cells() -> void:
	var g = GridModel.new(5, 7)
	var e = make_entry(["XX", "XX"])
	g.place(e, Vector2i(1, 1))
	check(g.remove(e), "removed")
	check(g.is_cell_free(Vector2i(1, 1)), "cell freed")
	check(not g.has_entry(e), "entry gone")
	check(not g.remove(e), "second remove returns false")


func test_move_and_rotate_validation() -> void:
	var g = GridModel.new(5, 7)
	var e = make_entry(["XXX"])
	g.place(e, Vector2i(0, 0))
	check(g.move(e, Vector2i(2, 3)), "free move works")
	check_eq(e.origin, Vector2i(2, 3), "origin updated")
	check(g.is_cell_free(Vector2i(0, 0)), "old cell freed")
	check(not g.move(e, Vector2i(3, 3)), "move out of bounds refused")
	check_eq(e.origin, Vector2i(2, 3), "origin kept after refused move")
	# a 3-wide bar rotated to 1x3 can overlap only itself -> allowed
	e.rotate_cw()
	check(g.can_place(e, Vector2i(2, 3), e), "rotated self-overlap ignored")


func test_placement_filter() -> void:
	var g = GridModel.new(3, 3)
	g.placement_filter = func(entry, _pos): return entry.has_tag("ok")
	var bad = make_entry(["X"], ["nope"])
	var good = make_entry(["X"], ["ok"])
	check(not g.place(bad, Vector2i(0, 0)), "filter rejects")
	check(g.place(good, Vector2i(0, 0)), "filter accepts")


func test_nearest_free_position() -> void:
	var g = GridModel.new(3, 3)
	var block = make_entry(["XX", "XX"])
	g.place(block, Vector2i(0, 0))
	var dot = make_entry(["X"])
	var p: Vector2i = g.find_nearest_free_position(dot, Vector2i(0, 0))
	check_eq(p, Vector2i(2, 0), "nearest free cell to the corner (row-major tie)")
	var big = make_entry(["XXX", "XXX", "XXX"])
	check_eq(g.find_nearest_free_position(big, Vector2i(0, 0)), Vector2i(-1, -1), "nothing fits")


func test_changed_signal() -> void:
	var g = GridModel.new(3, 3)
	var counter := [0]
	g.changed.connect(func(): counter[0] += 1)
	var e = make_entry(["X"])
	g.place(e, Vector2i(0, 0))
	g.move(e, Vector2i(1, 1))
	g.remove(e)
	check_eq(counter[0], 3, "place + move + remove emit changed")


# ---------------------------------------------------------------- wires

func test_wire_place_and_adjacency() -> void:
	var w = WireLayer.new(5, 7)
	check(w.place(Vector2i(1, 1)), "wire placed")
	check(not w.place(Vector2i(1, 1)), "one wire per cell")
	check(not w.place(Vector2i(9, 9)), "out of bounds")
	w.place(Vector2i(2, 1))
	w.place(Vector2i(1, 3))
	check(w.are_connected(Vector2i(1, 1), Vector2i(2, 1)), "adjacent wires auto-connect")
	check(not w.are_connected(Vector2i(1, 1), Vector2i(1, 3)), "distant wires do not")
	check_eq(w.get_connection_mask(Vector2i(1, 1)), 2, "only the right link")


func test_wire_toggle_breaks_link() -> void:
	var w = WireLayer.new(5, 7)
	w.place(Vector2i(0, 0))
	w.place(Vector2i(1, 0))
	w.place(Vector2i(2, 0))
	check_eq(w.get_network(Vector2i(0, 0)).size(), 3, "all three in one network")
	check_eq(w.toggle_connection(Vector2i(1, 0)), false, "toggled off")
	check(not w.are_connected(Vector2i(0, 0), Vector2i(1, 0)), "link broken")
	check_eq(w.get_network(Vector2i(0, 0)).size(), 1, "network split")
	check_eq(w.toggle_connection(Vector2i(1, 0)), true, "toggled back on")
	check_eq(w.get_network(Vector2i(0, 0)).size(), 3, "network restored")


func test_wire_layer_independent_of_main_layer() -> void:
	var g = GridModel.new(5, 7)
	var w = WireLayer.new(5, 7)
	var m = make_entry(["XXX", "XXX", "XXX"])
	g.place(m, Vector2i(0, 0))
	check(w.place(Vector2i(1, 1)), "wire may lie under a module")


func test_wire_remove_and_move() -> void:
	var w = WireLayer.new(5, 7)
	w.place(Vector2i(0, 0))
	check(w.move(Vector2i(0, 0), Vector2i(3, 3)), "moved")
	check(w.has_wire(Vector2i(3, 3)) and not w.has_wire(Vector2i(0, 0)), "positions swapped")
	check(w.remove(Vector2i(3, 3)), "removed")
	check(not w.remove(Vector2i(3, 3)), "second remove false")
