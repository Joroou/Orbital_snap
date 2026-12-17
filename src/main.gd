extends Node2D
## Scene bootstrap (V0.1 base + V0.2 simulation + V0.3 multi-shuttle + V0.4 mining).
## Builds everything in code and wires the layers:
##   DataRegistry -> PlatformModel (data) -> GridRenderer (view)
##   WorldInput (input) -> models; InventoryWindow (view) per opened container.
##   SimTicker drives power, adjacency and mining per platform.

const DataRegistry = preload("res://src/core/data_registry.gd")
const PlatformModel = preload("res://src/space/platform_model.gd")
const EventBus = preload("res://src/core/event_bus.gd")
const GridRendererScript = preload("res://src/grid/grid_renderer.gd")
const CameraRigScript = preload("res://src/space/camera_rig.gd")
const HudScript = preload("res://src/ui/hud.gd")
const WorldInputScript = preload("res://src/input/world_input.gd")
const InventoryWindowScript = preload("res://src/inventory/inventory_window.gd")
const SimTicker = preload("res://src/core/sim_ticker.gd")
const PowerNetwork = preload("res://src/simulation/power_network.gd")
const AdjacencyRules = preload("res://src/simulation/adjacency_rules.gd")
const MiningSystem = preload("res://src/simulation/mining_system.gd")
const ShuttleFlightScript = preload("res://src/space/shuttle_flight.gd")
const SpaceBackgroundScript = preload("res://src/space/space_background.gd")
const AutopilotModel = preload("res://src/space/autopilot_model.gd")
const PilotWindowScript = preload("res://src/ui/pilot_window.gd")
const FlightModelScript = preload("res://src/space/flight_model.gd")
const AsteroidScript = preload("res://src/space/asteroid.gd")

const CAMERA_RADIUS := 420.0

var registry = null
var camera = null
var hud = null
var world_input = null
var window_layer: CanvasLayer = null
var _windows: Dictionary = {}
var _bus = null
var pilot_window = null

## All spawned platforms (shuttles / stations) and the currently selected one.
var units: Array = []
var selected_unit: Dictionary = {}
var asteroids: Array = []
var _beam_layer: Node2D = null


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.0, 0.0, 0.0))
	EventBus.reset_instance()
	_bus = EventBus.get_instance()

	registry = DataRegistry.new()
	if not registry.load_all():
		push_warning("Data errors: %s" % str(registry.load_errors))

	var background := SpaceBackgroundScript.new()
	background.name = "SpaceBackground"
	add_child(background)

	camera = CameraRigScript.new()
	camera.name = "CameraRig"
	add_child(camera)

	window_layer = CanvasLayer.new()
	window_layer.name = "InventoryWindows"
	window_layer.layer = 5
	add_child(window_layer)

	hud = HudScript.new()
	hud.name = "Hud"
	add_child(hud)
	hud.platform_selected.connect(_select_platform)
	hud.wire_view_toggled.connect(_on_wire_view_toggled)
	_bus.pilot_open_requested.connect(_open_pilot_window)
	_bus.inventory_open_requested.connect(_open_inventory_window)

	world_input = WorldInputScript.new()
	world_input.name = "WorldInput"
	add_child(world_input)
	world_input.setup(null, null, registry, window_layer, hud)

	_spawn_asteroid("Asteroid_1", Vector2(180, 740), 480.0, 80)

	_spawn_shuttle("shuttle_1", "Shuttle 1", "starter_shuttle", Vector2.ZERO)
	_spawn_shuttle("shuttle_2", "Shuttle 2", "starter_shuttle_b", Vector2(360, 0))

	_beam_layer = Node2D.new()
	_beam_layer.name = "LaserBeams"
	_beam_layer.z_index = 10
	_beam_layer.draw.connect(_draw_laser_beams)
	add_child(_beam_layer)

	if not registry.load_errors.is_empty():
		push_warning("Preset errors: %s" % str(registry.load_errors))

	var hud_items: Array = []
	for u in units:
		hud_items.append({"id": u["id"], "name": u["name"]})
	if not units.is_empty():
		selected_unit = units[0]
		hud.set_platforms(hud_items, selected_unit["id"])
		camera.set_anchor(selected_unit["renderer"].get_center_global(), CAMERA_RADIUS)
		camera.anchor_rotation = _get_target_camera_rotation(selected_unit)
		camera.rotation = camera.anchor_rotation
		_refresh_camera_input()


func _spawn_asteroid(a_name: String, pos: Vector2, p_radius: float, p_max_ore: int) -> void:
	var ast = AsteroidScript.new()
	ast.name = a_name
	ast.position = pos
	ast.setup(p_radius, p_max_ore, "ore")
	ast.depleted.connect(func(node): asteroids.erase(node))
	add_child(ast)
	asteroids.append(ast)


func _spawn_shuttle(id: String, display_name: String, preset_id: String, spawn_pos: Vector2) -> Dictionary:
	var platform = PlatformModel.from_preset(registry, preset_id)
	if platform == null:
		push_error("Preset '%s' not found" % preset_id)
		return {}

	var shuttle = ShuttleFlightScript.new()
	shuttle.name = id
	shuttle.position = spawn_pos
	add_child(shuttle)

	var renderer = GridRendererScript.new()
	renderer.name = "GridRenderer"
	shuttle.add_child(renderer)
	renderer.bind_platform(platform)
	renderer.position = -Vector2(platform.width, platform.height) * renderer.CELL_SIZE * 0.5
	shuttle.bind_platform(platform)

	var power := PowerNetwork.new()
	var ticker = SimTicker.new(platform, SimTicker.DEFAULT_TICK_RATE)
	ticker.add_system(power)
	ticker.add_system(AdjacencyRules.new())
	ticker.add_system(MiningSystem.new(registry, power, _resolve_laser_target))

	world_input.add_platform(platform, renderer)

	var unit := {
		"id": id,
		"name": display_name,
		"kind": "shuttle",
		"root": shuttle,
		"shuttle": shuttle,
		"platform": platform,
		"renderer": renderer,
		"ticker": ticker,
		"autopilot": AutopilotModel.new(),
		"piloting": false,
	}
	units.append(unit)
	return unit


func _process(delta: float) -> void:
	if camera != null and world_input != null:
		camera.turn_input_enabled = not world_input.is_dragging()
	for u in units:
		if u["ticker"] != null:
			u["ticker"].advance(delta)
	if _beam_layer != null:
		_beam_layer.queue_redraw()


## Finds the nearest asteroid intersected by a strict ray from the laser nozzle cell.
## At rot = 0 the laser points DOWN (Vector2.DOWN).
func _resolve_laser_target(platform, laser) -> Dictionary:
	var unit := _find_unit_by_platform(platform)
	if unit.is_empty():
		return {}
	var renderer = unit["renderer"]
	var local_dir := Vector2.DOWN.rotated(float(laser.rot) * PI * 0.5)
	var nozzle_cell := _find_laser_nozzle_cell(laser, local_dir)
	var nozzle_local := (Vector2(nozzle_cell) + Vector2(0.5, 0.5)) * float(renderer.CELL_SIZE)
	var origin_world: Vector2 = renderer.to_global(nozzle_local)
	var dir_world: Vector2 = local_dir.rotated(renderer.global_rotation).normalized()
	var max_range: float = MiningSystem.get_range(laser)

	var best_ast = null
	var best_dist := INF
	var best_hit := Vector2.ZERO
	for ast in asteroids:
		if not is_instance_valid(ast) or ast.ore <= 0:
			continue
		var to_center: Vector2 = ast.global_position - origin_world
		var t_ca: float = to_center.dot(dir_world)
		if t_ca < 0.0:
			continue
		var d2: float = to_center.length_squared() - t_ca * t_ca
		var r2: float = ast.radius * ast.radius
		if d2 > r2:
			continue
		var t_hc: float = sqrt(maxf(r2 - d2, 0.0))
		var dist: float = maxf(t_ca - t_hc, 0.0)
		if dist <= max_range and dist < best_dist:
			best_dist = dist
			best_ast = ast
			best_hit = origin_world + dir_world * dist

	if best_ast == null:
		return {}
	return {
		"asteroid": best_ast,
		"origin": origin_world,
		"hit_point": best_hit,
		"distance": best_dist,
	}


func _find_laser_nozzle_cell(laser, local_dir: Vector2) -> Vector2i:
	var cells: Array = laser.get_cells_at(laser.origin)
	if cells.is_empty():
		return laser.origin
	var best: Vector2i = cells[0]
	var best_dot := -INF
	for c in cells:
		var d := Vector2(c).dot(local_dir)
		if d > best_dot:
			best_dot = d
			best = c
	return best


func _draw_laser_beams() -> void:
	var cam_rot: float = camera.rotation if camera != null else 0.0
	var font := ThemeDB.fallback_font
	for u in units:
		for e in u["platform"].main_grid.get_entries():
			if MiningSystem.is_miner(e) and bool(e.state.get("beam_active", false)):
				var a: Vector2 = e.state.get("beam_origin", Vector2.ZERO)
				var b: Vector2 = e.state.get("beam_hit", Vector2.ZERO)
				_beam_layer.draw_line(a, b, Color(1.0, 0.25, 0.2, 0.85), 4.0)
				_beam_layer.draw_line(a, b, Color(1.0, 0.85, 0.6, 0.95), 1.5)
				_beam_layer.draw_circle(b, 4.5, Color(1.0, 0.65, 0.25, 0.9))

				var ast = e.state.get("mining_target", null)
				if ast != null and is_instance_valid(ast) and ast.max_ore > 0:
					_beam_layer.draw_set_transform(b, cam_rot, Vector2.ONE)
					var bar_w := 52.0
					var bar_h := 6.0
					var bar_pos := Vector2(-bar_w * 0.5, -16.0)
					var ratio := clampf(float(ast.ore) / float(ast.max_ore), 0.0, 1.0)
					_beam_layer.draw_rect(Rect2(bar_pos - Vector2(1.5, 1.5), Vector2(bar_w + 3.0, bar_h + 3.0)), Color(0.06, 0.08, 0.12, 0.9))
					_beam_layer.draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(0.18, 0.20, 0.25))
					_beam_layer.draw_rect(Rect2(bar_pos, Vector2(bar_w * ratio, bar_h)), Color(0.92, 0.62, 0.22))
					if font != null:
						var label := "%d/%d" % [ast.ore, ast.max_ore]
						_beam_layer.draw_string(font, Vector2(-bar_w * 0.5, bar_pos.y - 3.0), label, HORIZONTAL_ALIGNMENT_CENTER, bar_w, 10, Color(0.95, 0.92, 0.85))
					_beam_layer.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Shuttle control. Manual (WASD) applies only to the selected shuttle in manual mode.
## Shuttles on autopilot continue flying independently even when not selected.
func _physics_process(_delta: float) -> void:
	for u in units:
		var s = u.get("shuttle", null)
		if s == null:
			continue
		s.has_pilot = true
		s.refresh_layout()
		s.input_throttle = 0.0
		s.input_strafe = 0.0
		s.input_turn = 0.0
		if not u["piloting"] or not s.can_fly():
			if u["piloting"] and u == selected_unit and hud != null:
				hud.show_status(s.block_reason(), Color(1.0, 0.6, 0.3))
			continue
		var ap = u["autopilot"]
		if ap.active:
			var accel: float = FlightModelScript.engine_accel(s.working_engines.size())
			var cmd: Dictionary = ap.step(s.global_position, s.rotation,
					s.linear_velocity, s.layout["forward"], accel)
			s.input_throttle = cmd["throttle"]
			s.input_turn = cmd["turn"]
		elif u == selected_unit:
			var t := 0.0
			if Input.is_physical_key_pressed(KEY_W):
				t += 1.0
			if Input.is_physical_key_pressed(KEY_S):
				t -= 1.0
			var st := 0.0
			if Input.is_physical_key_pressed(KEY_D):
				st += 1.0
			if Input.is_physical_key_pressed(KEY_A):
				st -= 1.0
			var r := 0.0
			if world_input == null or not world_input.is_dragging():
				if Input.is_physical_key_pressed(KEY_E):
					r += 1.0
				if Input.is_physical_key_pressed(KEY_Q):
					r -= 1.0
			s.input_throttle = t
			s.input_strafe = st
			s.input_turn = r

	if camera != null and not selected_unit.is_empty():
		var root: Node2D = selected_unit["root"]
		if not selected_unit["piloting"]:
			camera.anchor = root.global_position
			camera.anchor_rotation = _get_target_camera_rotation(selected_unit)
		else:
			_update_follow_angle()

	_refresh_pilot_menu()


func _find_unit_by_id(id: String) -> Dictionary:
	for u in units:
		if u["id"] == id:
			return u
	return {}


func _find_unit_by_platform(platform) -> Dictionary:
	for u in units:
		if u["platform"] == platform:
			return u
	return {}


func _find_unit_by_entry(entry) -> Dictionary:
	for u in units:
		if u["platform"].main_grid.has_entry(entry):
			return u
	return {}


func _select_platform(id: String) -> void:
	var target := _find_unit_by_id(id)
	if target.is_empty():
		return

	# If leaving a manually piloted ship, turn off manual piloting so WASD
	# moves the camera instead of steering the previous ship off-screen.
	if not selected_unit.is_empty() and selected_unit != target:
		if selected_unit["piloting"] and not selected_unit["autopilot"].active:
			selected_unit["piloting"] = false

	selected_unit = target
	if hud != null:
		hud.set_selected_platform(id)

	if camera != null:
		_refresh_camera_input()
		var s = selected_unit.get("shuttle", null)
		var ap = selected_unit.get("autopilot", null)
		if s != null and selected_unit["piloting"] and ap != null and ap.active:
			var angle_off := _get_angle_offset(selected_unit)
			if camera.follow_target == s:
				camera.follow_angle_offset = angle_off
				camera.center_smooth()
			else:
				camera.set_follow(s, angle_off)
		else:
			var root: Node2D = selected_unit["root"]
			camera.focus_anchor(root.global_position, _get_target_camera_rotation(selected_unit), CAMERA_RADIUS)

	_refresh_pilot_menu()


func _on_wire_view_toggled(on: bool) -> void:
	for u in units:
		u["renderer"].wire_view = on


func _get_angle_offset(unit: Dictionary) -> float:
	var s = unit.get("shuttle", null)
	if s != null and s.can_fly():
		return Vector2.UP.angle_to(s.layout["forward"])
	return 0.0


func _get_target_camera_rotation(unit: Dictionary) -> float:
	var root: Node2D = unit["root"]
	return root.global_rotation + _get_angle_offset(unit)


## Camera rotation so the nose points to the screen top (recomputed from the live layout).
func _update_follow_angle() -> void:
	if camera == null or selected_unit.is_empty():
		return
	var s = selected_unit.get("shuttle", null)
	if s == null or not s.can_fly():
		return
	camera.follow_angle_offset = Vector2.UP.angle_to(s.layout["forward"])


## Pilot mode on/off for a given unit. Camera follows the shuttle while piloting.
func _set_piloting(on: bool, unit: Dictionary = selected_unit) -> void:
	if unit.is_empty():
		return
	unit["piloting"] = on
	if not on:
		unit["autopilot"].override()
	if unit != selected_unit or camera == null:
		return
	var s = unit.get("shuttle", null)
	if s == null:
		return
	_refresh_camera_input()
	if on:
		camera.set_follow(s, _get_angle_offset(unit))
	else:
		camera.clear_follow()
		camera.set_anchor(s.global_position, CAMERA_RADIUS)
		camera.anchor_rotation = _get_target_camera_rotation(unit)


## Camera WASD rules. Free mode (not piloting): WASD moves the camera. Manual
## piloting: WASD steers the ship, the camera is locked to it and reads nothing.
## Autopilot: the ship flies itself, WASD moves the camera offset from the ship.
func _refresh_camera_input() -> void:
	if camera == null or selected_unit.is_empty():
		return
	var p: bool = selected_unit["piloting"]
	var a: bool = selected_unit["autopilot"].active
	camera.input_enabled = not p
	camera.follow_input_enabled = p and a


## Opens the pilot menu for a pilot module (double click in the world).
func _open_pilot_window(entry) -> void:
	var unit := _find_unit_by_entry(entry)
	if not unit.is_empty() and unit != selected_unit:
		_select_platform(unit["id"])
	if pilot_window == null:
		pilot_window = PilotWindowScript.new()
		pilot_window.name = "PilotWindow"
		window_layer.add_child(pilot_window)
		pilot_window.position = Vector2(440, 120)
		pilot_window.manual_requested.connect(_on_pilot_manual)
		pilot_window.autopilot_requested.connect(_on_pilot_autopilot)
		pilot_window.record_requested.connect(_on_pilot_record)
		pilot_window.close_requested.connect(func(): pilot_window.hide())
	pilot_window.show()
	window_layer.move_child(pilot_window, -1)
	_refresh_pilot_menu()


func _on_pilot_manual() -> void:
	if selected_unit.is_empty() or selected_unit.get("shuttle", null) == null:
		return
	var ap = selected_unit["autopilot"]
	if ap.active:
		# Если работал автопилот — перехватываем на ручное управление
		ap.override()
		_set_piloting(true, selected_unit)
	else:
		# Если уже в ручном режиме — выключаем пилотирование
		_set_piloting(not selected_unit["piloting"], selected_unit)
	_refresh_pilot_menu()


func _on_pilot_autopilot(on: bool) -> void:
	if selected_unit.is_empty() or selected_unit.get("shuttle", null) == null:
		return
	var ap = selected_unit["autopilot"]
	var s = selected_unit["shuttle"]
	if not on:
		ap.stop()
		_refresh_camera_input()
		_refresh_pilot_menu()
		return
	if not ap.has_both_points():
		if hud != null:
			hud.show_status("Record both points first", Color(1.0, 0.6, 0.3))
		_refresh_pilot_menu()
		return
	if not selected_unit["piloting"]:
		_set_piloting(true, selected_unit)
	if s.can_fly():
		ap.launch(s.global_position)
	_refresh_camera_input()
	_refresh_pilot_menu()


## Records the ship's current position and nose angle into point index (world coordinates).
func _on_pilot_record(index: int) -> void:
	if selected_unit.is_empty() or selected_unit.get("shuttle", null) == null:
		return
	var s = selected_unit["shuttle"]
	selected_unit["autopilot"].record_point(index, s.global_position, s.rotation)
	_refresh_pilot_menu()


func _refresh_pilot_menu() -> void:
	if pilot_window == null or not pilot_window.visible or selected_unit.is_empty():
		return
	var s = selected_unit.get("shuttle", null)
	if s == null:
		return
	var ap = selected_unit["autopilot"]
	var points := [ap.points[0] != null, ap.points[1] != null]
	pilot_window.set_status({
		"name": selected_unit["name"],
		"piloting": selected_unit["piloting"],
		"autopilot_on": ap.active,
		"phase": ap.phase,
		"target": ap.target_index + 1,
		"points": points,
		"can_fly": s.can_fly(),
		"reason": s.block_reason() if not s.can_fly() else "",
	})


func _open_inventory_window(entry) -> void:
	if entry == null or not entry.has_inventory():
		return
	var uid: int = entry.uid
	if _windows.has(uid) and is_instance_valid(_windows[uid]):
		window_layer.move_child(_windows[uid], -1)
		return
	var win: Control = InventoryWindowScript.new()
	win.name = "Window_%s_%d" % [entry.def_id, uid]
	window_layer.add_child(win)
	win.setup(entry)
	# cascade new windows to the right of the platform
	var n: int = _windows.size()
	win.position = Vector2(440 + 28 * (n % 6), 60 + 28 * (n % 6))
	win.close_requested.connect(_close_window.bind(uid))
	_windows[uid] = win


func _close_window(win: Control, uid: int) -> void:
	_windows.erase(uid)
	win.queue_free()
