extends RefCounted
## Pure flight math for the shuttle (V0.3). ZERO Node/rendering dependencies.
##
## Engine model: a thruster occupies 2 cells on the platform and has a NOZZLE
## cell one step beyond its tail (computed from its rotation, never stored).
## A nozzle counts only when it lies in open space (outside the platform grid).
## Thrust direction = the nozzle's exhaust direction. The ship's "forward" is
## the opposite of the SUM of working exhaust directions. If that sum is (near)
## zero, thrust is balanced on all sides and flight is blocked.
## Coordinates: cells in grid units; velocity in px/s (caller converts).

const MAX_SPEED := 1200.0
## Acceleration added per working engine (px/s^2).
const ACCEL_PER_ENGINE := 120.0
## Exponential damping (1/s) applied while no thrust is commanded.
const FRICTION := 1.5
## Constant turn speed while A or D is held (rad/s).
const TURN_RATE := 2.0
## Length of the summed exhaust vector (unit vectors) below which thrust counts as balanced.
const SYMMETRY_EPS := 0.25


## Exhaust direction of a thruster in grid space. Base thruster: nozzle up.
## Each rotation step is a clockwise quarter turn (screen coordinates, y down).
static func nozzle_dir(rot: int) -> Vector2i:
	var d := Vector2i(0, -1)
	for i in posmod(rot, 4):
		d = Vector2i(-d.y, d.x)
	return d


## Nozzle cell: the footprint cell furthest along dir, plus one step in dir.
static func nozzle_cell(cells: Array, dir: Vector2i) -> Vector2i:
	if cells.is_empty():
		return Vector2i.ZERO
	var best: Vector2i = cells[0]
	for c in cells:
		if c.x * dir.x + c.y * dir.y > best.x * dir.x + best.y * dir.y:
			best = c
	return best + dir


## True when a cell lies outside the platform grid (open space).
static func nozzle_in_space(cell: Vector2i, width: int, height: int) -> bool:
	return cell.x < 0 or cell.y < 0 or cell.x >= width or cell.y >= height

## True when a nozzle cell lies outside the platform's actual hull (works in cutouts).
static func nozzle_in_open_space(cell: Vector2i, platform) -> bool:
	if platform == null:
		return true
	return not platform.is_hull_cell(cell)


## Returns {ok: bool, reason: String, forward: Vector2, engine_count: int}.
## nozzles: Array of {cell: Vector2i, dir: Vector2i} for WORKING thrusters only.
## forward is a unit vector in layout space.
static func analyze_layout(hull_cells: Array, nozzles: Array) -> Dictionary:
	var result := {"ok": false, "reason": "", "forward": Vector2.ZERO, "engine_count": nozzles.size()}
	if hull_cells.is_empty():
		result["reason"] = "no_hull"
		return result
	if nozzles.is_empty():
		result["reason"] = "no_engines"
		return result
	var thrust_sum := Vector2.ZERO
	for n in nozzles:
		thrust_sum += Vector2(n["dir"]).normalized()
	if thrust_sum.length() < SYMMETRY_EPS:
		result["reason"] = "symmetric"
		return result
	result["ok"] = true
	result["forward"] = -thrust_sum.normalized()
	return result


## Acceleration produced by the given number of working engines.
static func engine_accel(engine_count: int) -> float:
	return ACCEL_PER_ENGINE * float(maxi(engine_count, 0))


## One integration step. state = {angle: float (rad), velocity: Vector2}.
## throttle: -1 (reverse), 0 (none), +1 (forward).
## strafe: -1 (left/A), 0 (none), +1 (right/D).
## turn: -1 (Q), 0, +1 (E).
## forward_local: forward direction at angle 0. Returns the new state.
static func step(state: Dictionary, dt: float, throttle: float, turn: float,
		engine_count: int, forward_local: Vector2, strafe: float = 0.0) -> Dictionary:
	var angle: float = float(state.get("angle", 0.0)) + clampf(turn, -1.0, 1.0) * TURN_RATE * dt
	var vel: Vector2 = state.get("velocity", Vector2.ZERO)

	var fwd := forward_local.normalized()
	var right := Vector2(-fwd.y, fwd.x)
	var thrust_local := fwd * clampf(throttle, -1.0, 1.0) + right * clampf(strafe, -1.0, 1.0)
	if thrust_local.length_squared() > 1.0:
		thrust_local = thrust_local.normalized()

	if thrust_local.is_zero_approx():
		vel *= exp(-FRICTION * dt)
	else:
		var dir := thrust_local.rotated(angle)
		vel += dir * engine_accel(engine_count) * dt

	vel = vel.limit_length(MAX_SPEED)
	return {"angle": angle, "velocity": vel}
