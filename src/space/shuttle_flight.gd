extends RigidBody2D
## V0.3/V0.4/V0.5 shuttle body. One RigidBody2D carries the whole assembled grid
## (the renderer is a child). Each physics tick it asks FlightModel for the
## step (manual input or autopilot command) and applies velocity/angle.
## Collision covers the entire platform rectangle; mass scales with platform
## area and installed modules so larger ships move less on impact.

const FlightModel = preload("res://src/space/flight_model.gd")
const AdjacencyRules = preload("res://src/simulation/adjacency_rules.gd")

const CELL_SIZE := 32.0

var platform = null
## Layout cache (recomputed by refresh_layout).
var layout: Dictionary = {}
## Engines whose fuel tank requirement is satisfied.
var working_engines: Array = []
## Set by the controller: true when the pilot module is installed.
var has_pilot: bool = false
## True while docking alignment or following a docked cluster leader (V0.5).
var docking_locked: bool = false
## True if this body is static or docked to a static station (V0.5).
var is_static_body: bool = false
## Manual inputs for the current tick (set by the controller).
var input_throttle: float = 0.0
var input_strafe: float = 0.0
var input_turn: float = 0.0

var _colliders: Array[CollisionShape2D] = []
var _collider_hull_version: int = -1


func _ready() -> void:
	gravity_scale = 0.0
	linear_damp = 0.0
	angular_damp = 0.0
	can_sleep = false
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	var mat := PhysicsMaterial.new()
	mat.bounce = 0.2
	mat.friction = 0.1
	physics_material_override = mat


## Binds a platform model and rebuilds the layout.
func bind_platform(p_platform) -> void:
	platform = p_platform
	refresh_layout()


## Hull cells: every cell covered by a main-layer entry.
## Nozzle cells: one step beyond each WORKING thruster, computed from its
## rotation. A thruster counts only if its adjacency is satisfied AND its nozzle
## lies in open space (not on any hull cell of this platform).
func refresh_layout() -> void:
	if platform == null:
		layout = {}
		working_engines = []
		return
	var hull: Array = []
	working_engines = []
	var nozzles: Array = []
	var rules := AdjacencyRules.new()
	var grid = platform.main_grid
	for e in grid.get_entries():
		var cells: Array = e.get_cells_at(e.origin)
		hull.append_array(cells)
		if not (e.has_tag("thruster") and rules.is_satisfied(platform, e)):
			continue
		var dir := FlightModel.nozzle_dir(e.rot)
		var nozzle := FlightModel.nozzle_cell(cells, dir)
		if FlightModel.nozzle_in_open_space(nozzle, platform):
			working_engines.append(e)
			nozzles.append({"cell": nozzle, "dir": dir})
	layout = FlightModel.analyze_layout(hull, nozzles)

	if platform.hull_version != _collider_hull_version:
		_collider_hull_version = platform.hull_version
		_rebuild_platform_collision()
	mass = maxf(float(platform.get_hull_count()) * 0.5 + float(hull.size()), 1.0)


func _rebuild_platform_collision() -> void:
	for col in _colliders:
		if col != null and is_instance_valid(col):
			col.queue_free()
	_colliders.clear()
	if platform == null:
		return
	var b: Rect2i = platform.get_bounds()
	var center_cells := Vector2(b.position) + Vector2(b.size) * 0.5
	for r in platform.get_collision_rects():
		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		# Slightly inset (-0.5 px per side) so flush docked edges don't push apart
		rect.size = Vector2(
				maxf(float(r.size.x) * CELL_SIZE - 1.0, 1.0),
				maxf(float(r.size.y) * CELL_SIZE - 1.0, 1.0))
		col.shape = rect
		var r_center := Vector2(r.position) + Vector2(r.size) * 0.5
		col.position = (r_center - center_cells) * CELL_SIZE
		add_child(col)
		_colliders.append(col)


## True when piloting and autopilot may run: pilot module installed, not static/docked-to-static,
## and the layout is valid (engines not symmetric, at least one working engine).
func can_fly() -> bool:
	if docking_locked or is_static_body:
		return false
	return has_pilot and bool(layout.get("ok", false))


## Human-readable reason for the warning UI, empty when flight is allowed.
func block_reason() -> String:
	if is_static_body:
		return "Docked to a static structure"
	if docking_locked:
		return "Locked for docking"
	if not has_pilot:
		return "Pilot module required"
	var r: String = String(layout.get("reason", ""))
	if r == "symmetric":
		return "Engines are symmetric: thrust is equal on all sides. Move engines to one side."
	if r == "no_engines":
		return "No working engines (need a fuel tank adjacent to each thruster)."
	if r == "no_hull":
		return "No hull."
	return ""


## Integration hook: the physics server reads the state we write here, so
## turning and thrust are not overwritten by the solver.
func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if docking_locked or is_static_body:
		state.linear_velocity = Vector2.ZERO
		state.angular_velocity = 0.0
		return
	if not can_fly():
		state.linear_velocity = state.linear_velocity.move_toward(Vector2.ZERO, 60.0 * state.step)
		state.angular_velocity = 0.0
		return
	var current_angle: float = state.transform.get_rotation()
	var next := FlightModel.step(
			{"angle": current_angle, "velocity": state.linear_velocity},
			state.step, input_throttle, input_turn, working_engines.size(),
			layout["forward"], input_strafe)
	state.transform = Transform2D(float(next["angle"]), state.transform.origin)
	state.linear_velocity = next["velocity"]
	state.angular_velocity = 0.0


func get_speed() -> float:
	return linear_velocity.length()


func is_moving(threshold: float = 1.0) -> bool:
	return get_speed() > threshold
