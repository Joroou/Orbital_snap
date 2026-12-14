extends RefCounted
## Pure autopilot state machine (V0.4). ZERO Node/rendering dependencies.

const FlightModel = preload("res://src/space/flight_model.gd")

enum Phase { IDLE, TURN, FLY, COAST, ROTATE }

const POS_EPS := 25.0
const ARRIVE_SPEED := 5.0
const ANGLE_EPS := 0.02
const TURN_EPS := 0.025
const TURN_SLOW := 0.3
const DRIFT_EPS := 0.35
## Доля от FlightModel.MAX_SPEED для крейсерской скорости автопилота.
const CRUISE_RATIO := 0.8

var points: Array = [null, null]
var phase: int = Phase.IDLE
var target_index: int = -1
var active: bool = false


func record_point(index: int, pos: Vector2, angle: float) -> bool:
	if index < 0 or index > 1:
		return false
	points[index] = {"pos": pos, "angle": wrapf(angle, -PI, PI)}
	return true


func has_both_points() -> bool:
	return points[0] != null and points[1] != null


func launch(current_pos: Vector2) -> bool:
	if not has_both_points():
		return false
	var d0: float = current_pos.distance_to(points[0]["pos"])
	var d1: float = current_pos.distance_to(points[1]["pos"])
	target_index = 0 if d0 <= d1 else 1
	active = true
	phase = Phase.TURN
	return true


func override() -> void:
	active = false
	phase = Phase.IDLE
	target_index = -1


func stop() -> void:
	override()


func get_target() -> Dictionary:
	if target_index < 0:
		return {}
	return points[target_index]


func step(pos: Vector2, angle: float, velocity: Vector2 = Vector2.ZERO,
		forward_local: Vector2 = Vector2.RIGHT, _unused_accel: float = 0.0) -> Dictionary:
	var cmd := {"throttle": 0.0, "turn": 0.0, "done_point": false}
	if not active or target_index < 0:
		return cmd

	var target: Dictionary = points[target_index]
	var fwd := forward_local.normalized()
	var to_t: Vector2 = target["pos"] - pos
	var dist := to_t.length()
	var cruise_speed := FlightModel.MAX_SPEED * CRUISE_RATIO

	match phase:
		Phase.ROTATE:
			var err_r := wrapf(float(target["angle"]) - angle, -PI, PI)
			if absf(err_r) <= ANGLE_EPS:
				cmd["done_point"] = true
				_advance()
			else:
				cmd["turn"] = _turn_cmd(err_r)
			return cmd

		Phase.COAST:
			if velocity.length() <= ARRIVE_SPEED:
				if dist <= POS_EPS:
					phase = Phase.ROTATE
				else:
					phase = Phase.TURN
			return cmd

		Phase.FLY:
			if dist <= POS_EPS and velocity.length() <= ARRIVE_SPEED:
				phase = Phase.ROTATE
				return cmd

			var v_to := velocity.dot(to_t / dist) if dist > 0.0 else 0.0
			if v_to > ARRIVE_SPEED:
				var stop_dist := (v_to - ARRIVE_SPEED) / FlightModel.FRICTION + v_to * 0.03
				if dist <= stop_dist:
					phase = Phase.COAST
					return cmd

			var err_f := _heading_error(to_t, angle, fwd)
			if absf(err_f) <= DRIFT_EPS:
				cmd["turn"] = _turn_cmd(err_f)
				if absf(err_f) <= TURN_EPS:
					cmd["throttle"] = 1.0 if v_to < cruise_speed else 0.0
				return cmd

			phase = Phase.TURN

	# Phase.TURN
	if dist <= POS_EPS:
		if velocity.length() <= ARRIVE_SPEED:
			phase = Phase.ROTATE
		else:
			phase = Phase.COAST
		return cmd

	var err_t := _heading_error(to_t, angle, fwd)
	if absf(err_t) > TURN_EPS:
		cmd["turn"] = _turn_cmd(err_t)
		return cmd

	phase = Phase.FLY
	return step(pos, angle, velocity, forward_local)


static func _turn_cmd(err: float) -> float:
	return clampf(err / TURN_SLOW, -1.0, 1.0)


func _heading_error(to_t: Vector2, angle: float, fwd: Vector2) -> float:
	var want := to_t.angle() - fwd.angle()
	return wrapf(want - angle, -PI, PI)


func _advance() -> void:
	target_index = 1 - target_index
	phase = Phase.TURN
