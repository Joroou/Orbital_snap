extends "res://tests/test_case.gd"
## V0.3 flight math: forward direction from engine centroid, symmetry block,
## thrust scaling, friction, speed cap and constant turn rate.

const FlightModel = preload("res://src/space/flight_model.gd")

## 3x3 hull at (0,0)-(2,2).
const HULL := [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0),
	Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1),
	Vector2i(0, 2), Vector2i(1, 2), Vector2i(2, 2),
]


func _near(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) < eps


# ---------------------------------------------------------------- nozzle

func test_base_thruster_nozzle_points_up() -> void:
	check_eq(FlightModel.nozzle_dir(0), Vector2i(0, -1), "rot 0 nozzle is up")


func test_nozzle_rotates_clockwise() -> void:
	check_eq(FlightModel.nozzle_dir(1), Vector2i(1, 0), "rot 1 nozzle is right")
	check_eq(FlightModel.nozzle_dir(2), Vector2i(0, 1), "rot 2 nozzle is down")
	check_eq(FlightModel.nozzle_dir(3), Vector2i(-1, 0), "rot 3 nozzle is left")


func test_nozzle_cell_is_one_step_past_tail() -> void:
	# horizontal pair on the top edge, nozzle up: exactly one step above a cell
	var cells := [Vector2i(0, 0), Vector2i(1, 0)]
	var n := FlightModel.nozzle_cell(cells, Vector2i(0, -1))
	check_eq(n.y, -1, "nozzle is one row above the footprint")
	check(n.x == 0 or n.x == 1, "nozzle sits above one of the footprint cells")

func test_nozzle_in_space_outside_grid() -> void:
	check(FlightModel.nozzle_in_space(Vector2i(2, -1), 5, 9), "cell above the grid is open space")
	check(not FlightModel.nozzle_in_space(Vector2i(2, 3), 5, 9), "cell inside the grid is not open space")


# ---------------------------------------------------------------- layout

## Nozzle record as passed by ShuttleFlight: {cell, dir} for a working thruster.
func _nz(cell: Vector2i, dir: Vector2i) -> Dictionary:
	return {"cell": cell, "dir": dir}


func test_nozzles_on_top_make_nose_point_down() -> void:
	var r := FlightModel.analyze_layout(HULL, [_nz(Vector2i(0, -1), Vector2i(0, -1)), _nz(Vector2i(2, -1), Vector2i(0, -1))])
	check(r["ok"], "layout is valid")
	check(r["forward"].is_equal_approx(Vector2.DOWN), "forward points away from nozzles (down)")


func test_nozzles_on_bottom_make_nose_point_up() -> void:
	var r := FlightModel.analyze_layout(HULL, [_nz(Vector2i(0, 3), Vector2i(0, 1)), _nz(Vector2i(2, 3), Vector2i(0, 1))])
	check(r["ok"], "layout is valid")
	check(r["forward"].is_equal_approx(Vector2.UP), "forward points away from nozzles (up)")


func test_side_nozzles_at_different_rows_keep_horizontal_forward() -> void:
	# both thrusters push right, placed on different rows: forward must be pure left
	var r := FlightModel.analyze_layout(HULL, [_nz(Vector2i(5, 0), Vector2i(1, 0)), _nz(Vector2i(5, 2), Vector2i(1, 0))])
	check(r["ok"], "layout is valid")
	check(r["forward"].is_equal_approx(Vector2.LEFT), "forward is left, not skewed by row offsets")


func test_balanced_side_nozzles_block_flight() -> void:
	# user case: one thruster on the left pushing left, one on the right pushing right
	var r := FlightModel.analyze_layout(HULL, [_nz(Vector2i(-1, 4), Vector2i(-1, 0)), _nz(Vector2i(5, 4), Vector2i(1, 0))])
	check(not r["ok"], "opposing side nozzles are blocked")
	check_eq(r["reason"], "symmetric", "reason is symmetric")


func test_opposing_nozzles_block_flight() -> void:
	var r := FlightModel.analyze_layout(HULL, [_nz(Vector2i(1, -1), Vector2i(0, -1)), _nz(Vector2i(1, 3), Vector2i(0, 1))])
	check(not r["ok"], "opposing nozzles are blocked")
	check_eq(r["reason"], "symmetric", "reason is symmetric")


func test_no_nozzles_block_flight() -> void:
	var r := FlightModel.analyze_layout(HULL, [])
	check(not r["ok"], "no working engines blocks flight")
	check_eq(r["reason"], "no_engines", "reason is no_engines")


func test_no_hull_blocks_flight() -> void:
	var r := FlightModel.analyze_layout([], [_nz(Vector2i(0, -1), Vector2i(0, -1))])
	check(not r["ok"], "no hull blocks flight")
	check_eq(r["reason"], "no_hull", "reason is no_hull")


# ---------------------------------------------------------------- thrust

func test_thrust_scales_with_engine_count() -> void:
	check(_near(FlightModel.engine_accel(2), 2.0 * FlightModel.engine_accel(1)), "two engines = twice the accel")
	check_eq(FlightModel.engine_accel(0), 0.0, "no engines = no accel")


func test_forward_thrust_moves_along_forward() -> void:
	var s := {"angle": 0.0, "velocity": Vector2.ZERO}
	s = FlightModel.step(s, 1.0, 1.0, 0.0, 2, Vector2.DOWN)
	check(s["velocity"].y > 0.0, "accelerates down (forward)")
	check(_near(s["velocity"].x, 0.0), "no sideways drift")


func test_reverse_thrust_moves_backwards() -> void:
	var s := {"angle": 0.0, "velocity": Vector2.ZERO}
	s = FlightModel.step(s, 1.0, -1.0, 0.0, 2, Vector2.DOWN)
	check(s["velocity"].y < 0.0, "S accelerates opposite to forward")


func test_more_engines_accelerate_faster() -> void:
	var a := FlightModel.step({"angle": 0.0, "velocity": Vector2.ZERO}, 0.1, 1.0, 0.0, 1, Vector2.DOWN)
	var b := FlightModel.step({"angle": 0.0, "velocity": Vector2.ZERO}, 0.1, 1.0, 0.0, 3, Vector2.DOWN)
	check(b["velocity"].length() > a["velocity"].length(), "more engines = faster acceleration")


# ---------------------------------------------------------------- friction

func test_friction_slows_without_thrust() -> void:
	var s := {"angle": 0.0, "velocity": Vector2(0, 100)}
	s = FlightModel.step(s, 1.0, 0.0, 0.0, 2, Vector2.DOWN)
	check(s["velocity"].length() < 100.0, "speed decreases without throttle")
	check(s["velocity"].length() > 0.0, "friction is small, not instant stop")


# ---------------------------------------------------------------- speed cap

func test_speed_is_capped() -> void:
	var s := {"angle": 0.0, "velocity": Vector2.ZERO}
	for i in 1000:
		s = FlightModel.step(s, 0.1, 1.0, 0.0, 5, Vector2.DOWN)
	check(s["velocity"].length() <= FlightModel.MAX_SPEED + 0.001, "never exceeds MAX_SPEED")


# ---------------------------------------------------------------- turning

func test_turn_rate_is_constant_while_held() -> void:
	var s := {"angle": 0.0, "velocity": Vector2.ZERO}
	s = FlightModel.step(s, 0.5, 0.0, 1.0, 2, Vector2.DOWN)
	check(_near(s["angle"], FlightModel.TURN_RATE * 0.5), "D turns right at constant rate")
	s = FlightModel.step(s, 0.5, 0.0, -1.0, 2, Vector2.DOWN)
	check(_near(s["angle"], 0.0), "A turns left back to zero")


func test_turn_does_not_depend_on_engines() -> void:
	var a := FlightModel.step({"angle": 0.0, "velocity": Vector2.ZERO}, 1.0, 0.0, 1.0, 0, Vector2.DOWN)
	var b := FlightModel.step({"angle": 0.0, "velocity": Vector2.ZERO}, 1.0, 0.0, 1.0, 5, Vector2.DOWN)
	check(_near(a["angle"], b["angle"]), "turn rate is independent of engine count")


func test_thrust_uses_current_heading() -> void:
	var s := {"angle": PI * 0.5, "velocity": Vector2.ZERO}
	s = FlightModel.step(s, 1.0, 1.0, 0.0, 2, Vector2.DOWN)
	check(absf(s["velocity"].x) > absf(s["velocity"].y), "after a quarter turn thrust goes sideways")
