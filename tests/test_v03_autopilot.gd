extends "res://tests/test_case.gd"
## V0.3 autopilot model: recording, nearest-first ordering, phase progression,
## endless cycle without docking, and manual override.

const AutopilotModel = preload("res://src/space/autopilot_model.gd")
const FlightModel = preload("res://src/space/flight_model.gd")



## Dynamic sim of the ship under the model's commands (1 engine, 60 px/s^2,
## turn 2 rad/s, dt 0.1 s). Returns the final state; log_done collects finished points.
func _run(ap, pos: Vector2, angle: float, max_steps: int, log_done: Array) -> Vector2:
	var vel := Vector2.ZERO
	var dt := 0.1
	for i in max_steps:
		var cmd: Dictionary = ap.step(pos, angle, vel, Vector2.RIGHT, 60.0)
		angle = wrapf(angle + float(cmd["turn"]) * 2.0 * dt, -PI, PI)
		if is_zero_approx(float(cmd["throttle"])):
			vel *= exp(-FlightModel.FRICTION * dt)
		else:
			vel += Vector2.RIGHT.rotated(angle) * float(cmd["throttle"]) * 60.0 * dt
		vel = vel.limit_length(300.0)
		pos += vel * dt
		if cmd["done_point"]:
			log_done.append(ap.target_index)
			if log_done.size() >= 4:
				break
	return pos

# ---------------------------------------------------------------- recording

func test_record_both_points() -> void:
	var ap = AutopilotModel.new()
	check(not ap.has_both_points(), "no points at start")
	check(ap.record_point(0, Vector2(100, 0), 0.5), "point 1 recorded")
	check(not ap.has_both_points(), "one point is not enough")
	check(ap.record_point(1, Vector2(0, 100), -0.5), "point 2 recorded")
	check(ap.has_both_points(), "both points present")


func test_record_rejects_bad_index() -> void:
	var ap = AutopilotModel.new()
	check(not ap.record_point(2, Vector2.ZERO, 0.0), "index 2 rejected")
	check(not ap.record_point(-1, Vector2.ZERO, 0.0), "index -1 rejected")


# ---------------------------------------------------------------- launch

func test_launch_requires_both_points() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(10, 0), 0.0)
	check(not ap.launch(Vector2.ZERO), "launch refused with one point")
	check(not ap.active, "not active after refused launch")


func test_nearer_point_is_first_target() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(1000, 0), 0.0)
	ap_record(ap, 1, Vector2(50, 0), 0.0)
	check(ap.launch(Vector2.ZERO), "launch accepted")
	check_eq(ap.target_index, 1, "point 2 (nearer) is first")


func test_phase_starts_with_turn() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(100, 0), 0.0)
	ap_record(ap, 1, Vector2(0, 100), 0.0)
	ap.launch(Vector2.ZERO)
	check_eq(ap.phase, AutopilotModel.Phase.TURN, "phase is TURN after launch")


# ---------------------------------------------------------------- stepping

func test_turn_when_facing_wrong_way() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(100, 0), 0.0)
	ap_record(ap, 1, Vector2(0, 100), 0.0)
	ap.launch(Vector2.ZERO)
	# Target is 'point 1' (nearer, distance 100 vs 100: tie goes to index 0).
	var cmd: Dictionary = ap.step(Vector2.ZERO, PI)
	check(float(cmd["turn"]) != 0.0, "turns while misaligned")
	check_eq(float(cmd["throttle"]), 0.0, "no thrust while turning")


func test_fly_when_aligned() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(100, 0), 0.0)
	ap_record(ap, 1, Vector2(0, -500), 0.0)
	ap.launch(Vector2.ZERO)
	var cmd: Dictionary = ap.step(Vector2.ZERO, 0.0)
	check_eq(ap.phase, AutopilotModel.Phase.FLY, "aligned -> FLY")
	check_eq(float(cmd["throttle"]), 1.0, "thrust forward while flying")


func test_rotate_to_saved_angle_after_arrival() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(0, 0), PI * 0.5)
	ap_record(ap, 1, Vector2(900, 0), 0.0)
	ap.launch(Vector2.ZERO)
	ap.phase = AutopilotModel.Phase.ROTATE
	ap.target_index = 0
	var cmd: Dictionary = ap.step(Vector2.ZERO, 0.0)
	check(float(cmd["turn"]) > 0.0, "rotates toward saved angle")
	check_eq(float(cmd["done_point"]), 0.0, "not done before reaching angle")


func test_done_point_switches_target() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(0, 0), 0.0)
	ap_record(ap, 1, Vector2(900, 0), 0.0)
	ap.launch(Vector2.ZERO)
	ap.phase = AutopilotModel.Phase.ROTATE
	ap.target_index = 0
	var cmd: Dictionary = ap.step(Vector2.ZERO, 0.0)
	check(cmd["done_point"], "point completed at saved angle")
	check_eq(ap.target_index, 1, "next target is the other point")
	check_eq(ap.phase, AutopilotModel.Phase.TURN, "next point starts with TURN")


# ---------------------------------------------------------------- cycle

func test_cycle_never_stops_without_docking() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(200, 0), 0.0)
	ap_record(ap, 1, Vector2(-200, 0), 0.0)
	ap.launch(Vector2.ZERO)
	var completed: Array = []
	_run(ap, Vector2.ZERO, 0.0, 20000, completed)
	check(completed.size() >= 4, "at least four points completed: %d" % completed.size())
	check(ap.active, "still active, no wait phase")
	if completed.size() >= 2:
		check(completed[0] != completed[1], "targets alternate")


# ---------------------------------------------------------------- override

func test_override_stops_autopilot() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(100, 0), 0.0)
	ap_record(ap, 1, Vector2(0, 100), 0.0)
	ap.launch(Vector2.ZERO)
	ap.override()
	check(not ap.active, "inactive after override")
	var cmd: Dictionary = ap.step(Vector2.ZERO, 0.0)
	check_eq(float(cmd["throttle"]), 0.0, "no commands after override")
	check_eq(float(cmd["turn"]), 0.0, "no turn after override")


func test_points_survive_override_and_relaunch() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(100, 0), 0.0)
	ap_record(ap, 1, Vector2(0, 100), 0.0)
	ap.launch(Vector2.ZERO)
	ap.stop()
	check(ap.has_both_points(), "points kept after stop")
	check(ap.launch(Vector2.ZERO), "can relaunch")


## Helper: records a point with plain arguments.
func ap_record(ap, index: int, pos: Vector2, angle: float) -> void:
	ap.record_point(index, pos, angle)


# ---------------------------------------------------------------- turn-first flight

func test_no_thrust_while_facing_away() -> void:
	# Target straight ahead, ship faces 90 degrees off: must turn with zero thrust.
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(300, 0), 0.0)
	ap_record(ap, 1, Vector2(-300, 0), 0.0)
	ap.launch(Vector2.ZERO)
	var cmd: Dictionary = ap.step(Vector2.ZERO, PI * 0.5, Vector2.ZERO, Vector2.RIGHT, 60.0)
	check_eq(float(cmd["throttle"]), 0.0, "no thrust until the nose points at the target")
	check(float(cmd["turn"]) != 0.0, "turns toward the target")


func test_full_turn_before_flight() -> void:
	# Run from a 170-degree misalignment: thrust must start only after alignment.
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(400, 0), 0.0)
	ap_record(ap, 1, Vector2(-400, 0), 0.0)
	ap.launch(Vector2.ZERO)
	var pos := Vector2.ZERO
	var angle := PI * 0.95
	var vel := Vector2.ZERO
	var thrust_before_aligned := false
	for i in 2000:
		var cmd: Dictionary = ap.step(pos, angle, vel, Vector2.RIGHT, 60.0)
		if float(cmd["throttle"]) > 0.0 and absf(wrapf(angle, -PI, PI)) > 0.1:
			thrust_before_aligned = true
		angle = wrapf(angle + float(cmd["turn"]) * 0.2, -PI, PI)
		vel += Vector2.RIGHT.rotated(angle) * float(cmd["throttle"]) * 6.0
		vel = vel.limit_length(300.0)
		pos += vel * 0.1
		if ap.phase != AutopilotModel.Phase.TURN:
			break
	check(not thrust_before_aligned, "no thrust while the nose is far from the target")


func test_brakes_and_stops_at_point() -> void:
	var ap = AutopilotModel.new()
	ap_record(ap, 0, Vector2(600, 0), 0.0)
	ap_record(ap, 1, Vector2(-600, 0), 0.0)
	ap.launch(Vector2.ZERO)
	var log: Array = []
	var end_pos := _run(ap, Vector2.ZERO, 0.0, 3000, log)
	check(log.size() >= 1, "first point reached")
	if log.size() >= 1:
		check(absf(end_pos.x) > 500.0, "parked near a target point (|x| > 500): %s" % str(end_pos))
	check(log.size() >= 2 or ap.active, "cycle continues")
