extends Node2D
## Scene bootstrap (V0.1 base + V0.2 simulation + V0.3 multi-shuttle + V0.4 mining + V0.5 docking).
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
const DockingWindowScript = preload("res://src/ui/docking_window.gd")
const DockingModel = preload("res://src/space/docking_model.gd")
const FlightModelScript = preload("res://src/space/flight_model.gd")
const AsteroidScript = preload("res://src/space/asteroid.gd")
const ConveyorSystem = preload("res://src/simulation/conveyor_system.gd")
const ProductionSystem = preload("res://src/simulation/production_system.gd")
const RecipeWindowScript = preload("res://src/ui/recipe_window.gd")
const FilterWindowScript = preload("res://src/ui/filter_window.gd")
const AdminPanelScript = preload("res://src/ui/admin_panel.gd")

const CAMERA_RADIUS := 420.0
const CELL_SIZE := 32.0
const MANUAL_DOCK_RANGE_CELLS := 6.0
const DOCK_APPROACH_SPEED := 90.0
const DOCK_TURN_SPEED := 2.4
const UNDOCK_PUSH := 18.0

var registry = null
var camera = null
var hud = null
var world_input = null
var window_layer: CanvasLayer = null
var _windows: Dictionary = {}
var _bus = null
var pilot_window = null
var docking_window = null
var active_docking_port = null
var recipe_window = null
var filter_window = null
var admin_panel = null
var _spawn_mode: String = ""
var _spawn_entry = null
var _spawn_def_id: String = ""
var _spawn_preset_id: String = ""
var _spawn_preset_static: bool = false
var _spawn_asteroid_cfg: Dictionary = {}
var _spawn_preview: Node2D = null
var _spawn_counter: int = 0
var _hl_inv_win = null

## All spawned platforms (shuttles / stations) and the currently selected one.
var units: Array = []
var selected_unit: Dictionary = {}
var asteroids: Array = []
var _beam_layer: Node2D = null

## V0.5 docking runtime state.
var active_dockings: Array = []
var docked_pairs: Array = []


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
	hud.admin_toggle_requested.connect(_toggle_admin_panel)
	_bus.pilot_open_requested.connect(_open_pilot_window)
	_bus.docking_open_requested.connect(_open_docking_window)
	_bus.inventory_open_requested.connect(_open_inventory_window)
	_bus.filter_open_requested.connect(_open_filter_window)

	world_input = WorldInputScript.new()
	world_input.name = "WorldInput"
	add_child(world_input)
	world_input.setup(null, null, registry, window_layer, hud)
	world_input.on_hull_changed = _on_platform_hull_changed

	_spawn_asteroid("Asteroid_Iron", Vector2(180, 740), 420.0, 80, "iron_ore")
	_spawn_asteroid("Asteroid_Copper", Vector2(-780, 680), 380.0, 80, "copper_ore")

	_spawn_shuttle("shuttle_1", "Shuttle 1", "starter_shuttle", Vector2.ZERO)
	_spawn_shuttle("shuttle_2", "Shuttle 2", "starter_shuttle_b", Vector2(360, 0))
	_spawn_station("station_1", "Station 1", "starter_station", Vector2(-2000, -2000))

	_beam_layer = Node2D.new()
	_beam_layer.name = "LaserBeams"
	_beam_layer.z_index = 10
	_beam_layer.draw.connect(_draw_laser_beams)
	add_child(_beam_layer)

	_spawn_preview = Node2D.new()
	_spawn_preview.name = "AdminSpawnPreview"
	_spawn_preview.z_index = 25
	_spawn_preview.draw.connect(_draw_spawn_preview)
	add_child(_spawn_preview)

	if not registry.load_errors.is_empty():
		push_warning("Preset errors: %s" % str(registry.load_errors))

	var hud_items: Array = []
	for u in units:
		hud_items.append({"id": u["id"], "name": u["name"]})
	if not units.is_empty():
		selected_unit = units[0]
		hud.set_platforms(hud_items, selected_unit["id"])
		camera.set_anchor(selected_unit["renderer"].get_center_global(), _get_camera_radius(selected_unit))
		_update_camera_zoom_min(selected_unit)
		camera.anchor_rotation = _get_target_camera_rotation(selected_unit)
		camera.rotation = camera.anchor_rotation
		_refresh_camera_input()


func _spawn_asteroid(a_name: String, pos: Vector2, p_radius: float, p_max_ore: int, p_ore_id: String = "iron_ore") -> void:
	var ast = AsteroidScript.new()
	ast.name = a_name
	ast.position = pos
	ast.setup(p_radius, p_max_ore, p_ore_id)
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
	var b: Rect2i = platform.get_bounds()
	renderer.position = -(Vector2(b.position) + Vector2(b.size) * 0.5) * renderer.CELL_SIZE
	shuttle.bind_platform(platform)

	var power := PowerNetwork.new()
	var ticker = SimTicker.new(platform, SimTicker.DEFAULT_TICK_RATE)
	ticker.add_system(power)
	ticker.add_system(AdjacencyRules.new())
	ticker.add_system(MiningSystem.new(registry, power, _resolve_laser_target))
	ticker.add_system(ProductionSystem.new(registry, power))
	ticker.add_system(ConveyorSystem.new())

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


func _spawn_station(id: String, display_name: String, preset_id: String, spawn_pos: Vector2) -> Dictionary:
	var unit := _spawn_shuttle(id, display_name, preset_id, spawn_pos)
	if unit.is_empty():
		return {}
	unit["kind"] = "station"
	unit["platform"].is_static = true
	var body = unit["shuttle"]
	body.is_static_body = true
	body.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	body.freeze = true
	return unit


func _process(delta: float) -> void:
	if camera != null and world_input != null:
		camera.turn_input_enabled = not world_input.is_dragging()
	for u in units:
		if u["ticker"] != null:
			u["ticker"].advance(delta)
	if _beam_layer != null:
		_beam_layer.queue_redraw()
	if _spawn_preview != null:
		var show_world_preview := (_spawn_mode != "")
		if _spawn_mode == "item" or _spawn_mode == "delete":
			var over_inv := _update_inv_spawn_highlight()
			show_world_preview = not over_inv
		_spawn_preview.visible = show_world_preview
		if show_world_preview:
			_spawn_preview.queue_redraw()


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


## Shuttle control & docking step.
func _physics_process(delta: float) -> void:
	_step_docking(delta)

	for u in units:
		var s = u.get("shuttle", null)
		if s == null:
			continue
		s.has_pilot = true
		s.refresh_layout()
		s.is_static_body = u["platform"].cluster_has_static()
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

	_sync_docked_followers()

	if camera != null and not selected_unit.is_empty():
		var root: Node2D = selected_unit["root"]
		if not selected_unit["piloting"]:
			camera.anchor = root.global_position
			camera.anchor_rotation = _get_target_camera_rotation(selected_unit)
		else:
			_update_follow_angle()

	_refresh_pilot_menu()
	_refresh_docking_menu()


# ---------------------------------------------------------------- V0.5 docking

func _step_docking(delta: float) -> void:
	# 1) Update port cooldowns and baseline edge/docked status
	for u in units:
		var p = u["platform"]
		for e in p.main_grid.get_entries():
			if not e.has_tag("docking_port"):
				continue
			if not e.state.has("auto_dock"):
				e.state["auto_dock"] = true
			var cd: float = float(e.state.get("docking_cooldown", 0.0))
			if cd > 0.0:
				cd = maxf(cd - delta, 0.0)
				e.state["docking_cooldown"] = cd
			if _is_port_docked(e):
				e.state["docking_status"] = "docked"
			elif _is_port_approaching(e):
				e.state["docking_status"] = "approaching"
			elif cd > 0.0:
				e.state["docking_status"] = "cooldown"
			elif not DockingModel.is_port_on_edge(p, e):
				e.state["docking_status"] = "not_on_edge"
			elif String(e.state.get("docking_status", "")) != "blocked":
				e.state["docking_status"] = "idle"

	# 2) Advance active docking alignments
	for i in range(active_dockings.size() - 1, -1, -1):
		var task: Dictionary = active_dockings[i]
		var lu: Dictionary = task["leader_unit"]
		var fu: Dictionary = task["follower_unit"]
		var lp = task["leader_port"]
		var fp = task["follower_port"]
		if not lu["platform"].main_grid.has_entry(lp) or not fu["platform"].main_grid.has_entry(fp):
			fu["shuttle"].docking_locked = false
			active_dockings.remove_at(i)
			continue
		if not DockingModel.is_port_on_edge(lu["platform"], lp) or not DockingModel.is_port_on_edge(fu["platform"], fp):
			fu["shuttle"].docking_locked = false
			active_dockings.remove_at(i)
			continue

		var ls = lu["shuttle"]
		var fs = fu["shuttle"]
		var target := DockingModel.compute_dock_transform_bounds(
				ls.global_position, ls.global_rotation,
				lu["platform"].get_bounds(),
				lp.origin, DockingModel.port_dir(lp.rot),
				fu["platform"].get_bounds(),
				fp.origin, DockingModel.port_dir(fp.rot),
				CELL_SIZE)
		var t_pos: Vector2 = target["position"]
		var t_rot: float = float(target["rotation"])

		fs.docking_locked = true
		fs.global_position = fs.global_position.move_toward(t_pos, DOCK_APPROACH_SPEED * delta)
		var angle_diff := wrapf(t_rot - fs.global_rotation, -PI, PI)
		var max_step := DOCK_TURN_SPEED * delta
		if absf(angle_diff) <= max_step:
			fs.global_rotation = t_rot
		else:
			fs.global_rotation += signf(angle_diff) * max_step

		if fs.global_position.distance_to(t_pos) <= 0.75 and absf(wrapf(t_rot - fs.global_rotation, -PI, PI)) <= 0.015:
			fs.global_position = t_pos
			fs.global_rotation = t_rot
			_finalize_dock(lu, fu, lp, fp)
			active_dockings.remove_at(i)

	# 3) Auto-dock check (strictly 1-cell range)
	for i in units.size():
		var ua: Dictionary = units[i]
		for pa in ua["platform"].main_grid.get_entries():
			if not pa.has_tag("docking_port") or not bool(pa.state.get("auto_dock", true)):
				continue
			if _is_port_busy(pa) or float(pa.state.get("docking_cooldown", 0.0)) > 0.0:
				continue
			if not DockingModel.is_port_on_edge(ua["platform"], pa):
				continue
			var match_info := _find_best_dock_target(ua, pa, DockingModel.get_port_range_cells(pa), true)
			if not match_info.is_empty():
				_start_dock_alignment(ua, pa, match_info["unit"], match_info["port"])


func _sync_docked_followers() -> void:
	# Remove broken links first.
	for i in range(docked_pairs.size() - 1, -1, -1):
		var pair: Dictionary = docked_pairs[i]
		var lu: Dictionary = pair["leader_unit"]
		var fu: Dictionary = pair["follower_unit"]
		var lp = pair["leader_port"]
		var fp = pair["follower_port"]
		if not lu["platform"].main_grid.has_entry(lp) or not fu["platform"].main_grid.has_entry(fp):
			_break_docked_pair(i, false)

	if docked_pairs.is_empty():
		return

	# Find root platforms (never appear as follower_unit) and propagate transforms via BFS.
	var follower_plats: Array = []
	for pair in docked_pairs:
		follower_plats.append(pair["follower_unit"]["platform"])

	var queue: Array = []
	for pair in docked_pairs:
		var lp = pair["leader_unit"]["platform"]
		if not follower_plats.has(lp) and not queue.has(lp):
			queue.append(lp)

	var visited: Array = queue.duplicate()
	while not queue.is_empty():
		var cur_plat = queue.pop_front()
		for pair in docked_pairs:
			if pair["leader_unit"]["platform"] != cur_plat:
				continue
			var fu: Dictionary = pair["follower_unit"]
			var fp = fu["platform"]
			var ls = pair["leader_unit"]["shuttle"]
			var fs = fu["shuttle"]
			var rel_pos: Vector2 = pair["rel_pos"]
			var rel_rot: float = float(pair["rel_rot"])
			fs.global_position = ls.global_position + rel_pos.rotated(ls.global_rotation)
			fs.global_rotation = ls.global_rotation + rel_rot
			if not visited.has(fp):
				visited.append(fp)
				queue.append(fp)


func _is_port_docked(port) -> bool:
	for pair in docked_pairs:
		if pair["leader_port"] == port or pair["follower_port"] == port:
			return true
	return false


func _is_port_approaching(port) -> bool:
	for task in active_dockings:
		if task["leader_port"] == port or task["follower_port"] == port:
			return true
	return false


func _is_port_busy(port) -> bool:
	return _is_port_docked(port) or _is_port_approaching(port)


func _find_best_dock_target(unit_a: Dictionary, port_a, max_range_cells: float, require_remote_auto: bool) -> Dictionary:
	var plat_a = unit_a["platform"]
	if not DockingModel.is_port_on_edge(plat_a, port_a):
		return {}
	var dir_a := DockingModel.port_dir(port_a.rot)
	var face_a_local := DockingModel.port_face_local(port_a.origin, dir_a, Vector2i(plat_a.width, plat_a.height), CELL_SIZE)
	var root_a: Node2D = unit_a["shuttle"]
	var face_a_world := root_a.global_position + face_a_local.rotated(root_a.global_rotation)
	var max_dist := max_range_cells * CELL_SIZE

	var best := {}
	var best_dist := INF
	for unit_b in units:
		if unit_b == unit_a:
			continue
		var plat_b = unit_b["platform"]
		if plat_b.is_docked() and plat_a.get_docked_cluster().has(plat_b):
			continue
		for port_b in plat_b.main_grid.get_entries():
			if not port_b.has_tag("docking_port"):
				continue
			if require_remote_auto and not bool(port_b.state.get("auto_dock", true)):
				continue
			if _is_port_busy(port_b) or float(port_b.state.get("docking_cooldown", 0.0)) > 0.0:
				continue
			if not DockingModel.is_port_on_edge(plat_b, port_b):
				continue
			var dir_b := DockingModel.port_dir(port_b.rot)
			var face_b_local := DockingModel.port_face_local(port_b.origin, dir_b, Vector2i(plat_b.width, plat_b.height), CELL_SIZE)
			var root_b: Node2D = unit_b["shuttle"]
			var face_b_world := root_b.global_position + face_b_local.rotated(root_b.global_rotation)
			var dist := face_a_world.distance_to(face_b_world)
			if dist <= max_dist and dist < best_dist:
				best_dist = dist
				best = {
					"unit": unit_b,
					"port": port_b,
					"distance": dist,
					"distance_cells": dist / CELL_SIZE,
				}
	return best


func _start_dock_alignment(unit_a: Dictionary, port_a, unit_b: Dictionary, port_b) -> bool:
	var leader_unit := unit_a
	var leader_port = port_a
	var follower_unit := unit_b
	var follower_port = port_b

	var a_static: bool = unit_a["platform"].cluster_has_static()
	var b_static: bool = unit_b["platform"].cluster_has_static()
	if a_static and b_static:
		port_a.state["docking_status"] = "blocked"
		port_b.state["docking_status"] = "blocked"
		return false

	var a_docked: bool = unit_a["platform"].is_docked()
	var b_docked: bool = unit_b["platform"].is_docked()
	var mass_a: float = unit_a["shuttle"].mass
	var mass_b: float = unit_b["shuttle"].mass
	var a_leads := true
	if b_static and not a_static:
		a_leads = false
	elif a_static and not b_static:
		a_leads = true
	elif b_docked and not a_docked:
		a_leads = false
	elif a_docked and not b_docked:
		a_leads = true
	elif not is_equal_approx(mass_a, mass_b):
		a_leads = mass_a > mass_b
	else:
		a_leads = units.find(unit_a) < units.find(unit_b)

	if not a_leads:
		leader_unit = unit_b
		leader_port = port_b
		follower_unit = unit_a
		follower_port = port_a

	var ls = leader_unit["shuttle"]
	var fs = follower_unit["shuttle"]
	var lp_plat = leader_unit["platform"]
	var fp_plat = follower_unit["platform"]
	var target := DockingModel.compute_dock_transform_bounds(
			ls.global_position, ls.global_rotation,
			lp_plat.get_bounds(),
			leader_port.origin, DockingModel.port_dir(leader_port.rot),
			fp_plat.get_bounds(),
			follower_port.origin, DockingModel.port_dir(follower_port.rot),
			CELL_SIZE)


	if DockingModel.path_intersects_shapes(
			fs.global_position, fs.global_rotation,
			target["position"], float(target["rotation"]),
			fp_plat.get_collision_rects(), fp_plat.get_bounds(),
			ls.global_position, ls.global_rotation,
			lp_plat.get_collision_rects(), lp_plat.get_bounds(),
			CELL_SIZE):
		port_a.state["docking_status"] = "blocked"
		port_b.state["docking_status"] = "blocked"
		return false


	_set_piloting(false, follower_unit)
	_reparent_cluster_root(follower_unit)
	var follower_cluster: Array = follower_unit["platform"].get_docked_cluster()
	for u in units:
		if follower_cluster.has(u["platform"]):
			_set_piloting(false, u)
	fs.docking_locked = true
	_set_piloting(false, follower_unit)
	fs.docking_locked = true
	port_a.state["docking_status"] = "approaching"
	port_b.state["docking_status"] = "approaching"
	active_dockings.append({
		"leader_unit": leader_unit,
		"follower_unit": follower_unit,
		"leader_port": leader_port,
		"follower_port": follower_port,
	})
	if hud != null:
		hud.show_status("Docking %s -> %s..." % [follower_unit["name"], leader_unit["name"]], Color(0.45, 0.9, 1.0))
	return true


func _finalize_dock(leader_unit: Dictionary, follower_unit: Dictionary, leader_port, follower_port) -> void:
	var lp_plat = leader_unit["platform"]
	var fp_plat = follower_unit["platform"]
	var l_dir := DockingModel.port_dir(leader_port.rot)
	var f_dir := DockingModel.port_dir(follower_port.rot)

	var pairs := DockingModel.compute_seam_pairs_for_platforms(
			lp_plat, leader_port.origin, l_dir,
			fp_plat, follower_port.origin, f_dir)
	var pairs_l: Array = []
	var pairs_f: Array = []
	for item in pairs:
		pairs_l.append({"local_cell": item["cell_a"], "remote_cell": item["cell_b"]})
		pairs_f.append({"local_cell": item["cell_b"], "remote_cell": item["cell_a"]})

	lp_plat.add_dock_link({
		"local_cell": leader_port.origin,
		"local_dir": l_dir,
		"remote_platform": fp_plat,
		"remote_cell": follower_port.origin,
		"remote_dir": f_dir,
		"seam_pairs": pairs_l,
		"local_port": leader_port,
		"remote_port": follower_port,
	})
	fp_plat.add_dock_link({
		"local_cell": follower_port.origin,
		"local_dir": f_dir,
		"remote_platform": lp_plat,
		"remote_cell": leader_port.origin,
		"remote_dir": l_dir,
		"seam_pairs": pairs_f,
		"local_port": follower_port,
		"remote_port": leader_port,
	})

	var ls = leader_unit["shuttle"]
	var fs = follower_unit["shuttle"]
	ls.add_collision_exception_with(fs)
	fs.add_collision_exception_with(ls)
	fs.docking_locked = true

	var rel_pos: Vector2 = (fs.global_position - ls.global_position).rotated(-ls.global_rotation)
	var rel_rot: float = wrapf(fs.global_rotation - ls.global_rotation, -PI, PI)

	# Add a proxy CollisionShape2D on the leader body so the docked follower keeps
	# solid physics collision against asteroids and other ships while following.
	var proxy_collider := CollisionShape2D.new()
	var proxy_rect := RectangleShape2D.new()
	proxy_rect.size = Vector2(fp_plat.width, fp_plat.height) * CELL_SIZE
	proxy_collider.shape = proxy_rect
	proxy_collider.position = rel_pos
	proxy_collider.rotation = rel_rot
	ls.add_child(proxy_collider)

	# Keep both renderers redrawing when wires on either platform are toggled/edited.
	var lr = leader_unit["renderer"]
	var fr = follower_unit["renderer"]
	if not fp_plat.wire_layer.changed.is_connected(lr.queue_redraw):
		fp_plat.wire_layer.changed.connect(lr.queue_redraw)
	if not lp_plat.wire_layer.changed.is_connected(fr.queue_redraw):
		lp_plat.wire_layer.changed.connect(fr.queue_redraw)
	lr.queue_redraw()
	fr.queue_redraw()

	docked_pairs.append({
		"leader_unit": leader_unit,
		"follower_unit": follower_unit,
		"leader_port": leader_port,
		"follower_port": follower_port,
		"rel_pos": rel_pos,
		"rel_rot": rel_rot,
		"proxy_collider": proxy_collider,
	})
	leader_port.state["docking_status"] = "docked"
	follower_port.state["docking_status"] = "docked"
	if lp_plat.cluster_has_static():
		if leader_unit["piloting"]:
			_set_piloting(false, leader_unit)
		if follower_unit["piloting"]:
			_set_piloting(false, follower_unit)
		_refresh_pilot_menu()
	if hud != null:
		hud.show_status("Docked: %s + %s" % [leader_unit["name"], follower_unit["name"]], Color(0.35, 0.95, 0.5))


func _undock_port(port) -> void:
	for i in range(docked_pairs.size() - 1, -1, -1):
		var pair: Dictionary = docked_pairs[i]
		if pair["leader_port"] == port or pair["follower_port"] == port:
			_break_docked_pair(i, true)
			return


func _break_docked_pair(idx: int, apply_cooldown_and_push: bool) -> void:
	var pair: Dictionary = docked_pairs[idx]
	docked_pairs.remove_at(idx)
	var lu: Dictionary = pair["leader_unit"]
	var fu: Dictionary = pair["follower_unit"]
	var lp = pair["leader_port"]
	var fp = pair["follower_port"]

	lu["platform"].remove_dock_links_with(fu["platform"])
	fu["platform"].remove_dock_links_with(lu["platform"])

	var proxy_col = pair.get("proxy_collider", null)
	if proxy_col != null and is_instance_valid(proxy_col):
		proxy_col.queue_free()

	var lr = lu["renderer"]
	var fr = fu["renderer"]
	if fu["platform"].wire_layer.changed.is_connected(lr.queue_redraw):
		fu["platform"].wire_layer.changed.disconnect(lr.queue_redraw)
	if lu["platform"].wire_layer.changed.is_connected(fr.queue_redraw):
		lu["platform"].wire_layer.changed.disconnect(fr.queue_redraw)
	lr.queue_redraw()
	fr.queue_redraw()

	var ls = lu["shuttle"]
	var fs = fu["shuttle"]
	ls.remove_collision_exception_with(fs)
	fs.remove_collision_exception_with(ls)
	fs.docking_locked = false

	if apply_cooldown_and_push:
		var push_dir := Vector2(DockingModel.port_dir(lp.rot)).rotated(ls.global_rotation).normalized()
		fs.global_position += push_dir * UNDOCK_PUSH
		var cd := maxf(DockingModel.get_port_cooldown(lp), DockingModel.get_port_cooldown(fp))
		lp.state["docking_cooldown"] = cd
		fp.state["docking_cooldown"] = cd
		lp.state["docking_status"] = "cooldown"
		fp.state["docking_status"] = "cooldown"
		if hud != null:
			hud.show_status("Undocked: %s / %s (cooldown %.0fs)" % [lu["name"], fu["name"], cd], Color(1.0, 0.85, 0.4))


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
			camera.focus_anchor(root.global_position, _get_target_camera_rotation(selected_unit), _get_camera_radius(selected_unit))
			_update_camera_zoom_min(selected_unit)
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


func _get_camera_radius(unit: Dictionary) -> float:
	if unit.is_empty():
		return CAMERA_RADIUS
	var plat = unit.get("platform", null)
	if plat == null:
		return CAMERA_RADIUS
	var b: Rect2i = plat.get_bounds()
	var max_side_px: float = float(maxi(b.size.x, b.size.y)) * CELL_SIZE
	return maxf(CAMERA_RADIUS, max_side_px * 1.5)


func _update_camera_zoom_min(unit: Dictionary) -> void:
	if camera == null or unit.is_empty():
		return
	var plat = unit.get("platform", null)
	if plat == null:
		return
	var b: Rect2i = plat.get_bounds()
	var size_px := Vector2(maxf(float(b.size.x) * CELL_SIZE, 1.0), maxf(float(b.size.y) * CELL_SIZE, 1.0))
	var vp_size := get_viewport().get_visible_rect().size
	# Fit the whole platform on screen with 25% margin
	var fit_zoom := minf(vp_size.x / (size_px.x * 1.25), vp_size.y / (size_px.y * 1.25))
	camera.set_zoom_min(minf(camera.ZOOM_MIN_BASE, fit_zoom))


func _update_follow_angle() -> void:
	if camera == null or selected_unit.is_empty():
		return
	var s = selected_unit.get("shuttle", null)
	if s == null or not s.can_fly():
		return
	camera.follow_angle_offset = Vector2.UP.angle_to(s.layout["forward"])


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
		camera.set_anchor(s.global_position, _get_camera_radius(selected_unit))
		_update_camera_zoom_min(selected_unit)
		camera.anchor_rotation = _get_target_camera_rotation(unit)


func _refresh_camera_input() -> void:
	if camera == null or selected_unit.is_empty():
		return
	var p: bool = selected_unit["piloting"]
	var a: bool = selected_unit["autopilot"].active
	camera.input_enabled = not p
	camera.follow_input_enabled = p and a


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
	_refresh_pilot_menu()


func _open_docking_window(entry) -> void:
	active_docking_port = entry
	var unit := _find_unit_by_entry(entry)
	if not unit.is_empty() and unit != selected_unit:
		_select_platform(unit["id"])
	if docking_window == null:
		docking_window = DockingWindowScript.new()
		docking_window.name = "DockingWindow"
		window_layer.add_child(docking_window)
		docking_window.position = Vector2(440, 320)
		docking_window.auto_dock_toggled.connect(_on_docking_auto_toggled)
		docking_window.dock_requested.connect(_on_docking_force_dock)
		docking_window.undock_requested.connect(_on_docking_undock)
		docking_window.close_requested.connect(func(): docking_window.hide())
	docking_window.show()
	_refresh_docking_menu()


func _on_docking_auto_toggled(on: bool) -> void:
	if active_docking_port == null:
		return
	active_docking_port.state["auto_dock"] = on
	_refresh_docking_menu()


func _on_docking_force_dock() -> void:
	if active_docking_port == null:
		return
	var ua := _find_unit_by_entry(active_docking_port)
	if ua.is_empty():
		return
	var match_info := _find_best_dock_target(ua, active_docking_port, MANUAL_DOCK_RANGE_CELLS, false)
	if match_info.is_empty():
		if hud != null:
			hud.show_status("No valid facing docking port within %.0f cells" % MANUAL_DOCK_RANGE_CELLS, Color(1.0, 0.6, 0.3))
		return
	_start_dock_alignment(ua, active_docking_port, match_info["unit"], match_info["port"])
	_refresh_docking_menu()


func _on_docking_undock() -> void:
	if active_docking_port == null:
		return
	_undock_port(active_docking_port)
	_refresh_docking_menu()


func _refresh_docking_menu() -> void:
	if docking_window == null or not docking_window.visible:
		return
	if active_docking_port == null:
		docking_window.hide()
		return
	var ua := _find_unit_by_entry(active_docking_port)
	if ua.is_empty():
		docking_window.hide()
		return
	var is_docked := _is_port_docked(active_docking_port)
	var partner_name := ""
	var dist_cells := -1.0
	var can_dock := false
	if is_docked:
		for pair in docked_pairs:
			if pair["leader_port"] == active_docking_port:
				partner_name = pair["follower_unit"]["name"]
				break
			elif pair["follower_port"] == active_docking_port:
				partner_name = pair["leader_unit"]["name"]
				break
	else:
		var match_info := _find_best_dock_target(ua, active_docking_port, MANUAL_DOCK_RANGE_CELLS, false)
		if not match_info.is_empty():
			can_dock = true
			partner_name = match_info["unit"]["name"]
			dist_cells = float(match_info["distance_cells"])
	docking_window.set_status({
		"name": ua["name"],
		"status": String(active_docking_port.state.get("docking_status", "idle")),
		"auto_dock": bool(active_docking_port.state.get("auto_dock", true)),
		"is_docked": is_docked,
		"can_dock": can_dock,
		"cooldown": float(active_docking_port.state.get("docking_cooldown", 0.0)),
		"partner_name": partner_name,
		"distance_cells": dist_cells,
		"reason": "",
	})


func _on_pilot_manual() -> void:
	if selected_unit.is_empty() or selected_unit.get("shuttle", null) == null:
		return
	var ap = selected_unit["autopilot"]
	if ap.active:
		ap.override()
		_set_piloting(true, selected_unit)
	else:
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
	if entry == null:
		return
	if ProductionSystem.is_machine(entry) and not ProductionSystem.is_auto_recipe(entry):
		if String(entry.state.get("recipe_id", "")) == "":
			_open_recipe_window(entry)
			return
	if not entry.has_inventory():
		return
	var uid: int = entry.uid
	if _windows.has(uid) and is_instance_valid(_windows[uid]):
		window_layer.move_child(_windows[uid], -1)
		_refresh_window_recipe(entry)
		return
	var win: Control = InventoryWindowScript.new()
	win.name = "Window_%s_%d" % [entry.def_id, uid]
	window_layer.add_child(win)
	win.setup(entry)
	var n: int = _windows.size()
	win.position = Vector2(440 + 28 * (n % 6), 60 + 28 * (n % 6))
	win.close_requested.connect(_close_window.bind(uid))
	win.recipe_change_requested.connect(_open_recipe_window)
	_windows[uid] = win
	_refresh_window_recipe(entry)


func _refresh_window_recipe(entry) -> void:
	if entry == null or not _windows.has(entry.uid):
		return
	var win = _windows[entry.uid]
	if not is_instance_valid(win) or not win.has_method("set_recipe_label"):
		return
	var rid := String(entry.state.get("recipe_id", ""))
	if rid == "":
		win.set_recipe_label("")
		return
	for r in registry.get_crafting_recipes():
		if String(r.get("id", "")) == rid:
			win.set_recipe_label(String(r.get("display_name", rid)))
			return
	win.set_recipe_label(rid)


func _open_recipe_window(entry) -> void:
	if recipe_window == null:
		recipe_window = RecipeWindowScript.new()
		recipe_window.name = "RecipeWindow"
		window_layer.add_child(recipe_window)
		recipe_window.position = Vector2(460, 140)
		recipe_window.recipe_selected.connect(_on_recipe_selected)
		recipe_window.close_requested.connect(func(): recipe_window.hide())
	recipe_window.setup(entry, registry.get_crafting_recipes())
	recipe_window.show()
	window_layer.move_child(recipe_window, -1)


func _on_recipe_selected(machine, recipe_id: String) -> void:
	if machine == null:
		return
	machine.state["recipe_id"] = recipe_id
	if recipe_window != null:
		recipe_window.hide()
	_open_inventory_window(machine)


func _close_window(win: Control, uid: int) -> void:
	_windows.erase(uid)
	win.queue_free()


func _reparent_cluster_root(root_unit: Dictionary) -> void:
	var visited: Array = [root_unit["platform"]]
	var queue: Array = [root_unit["platform"]]
	while not queue.is_empty():
		var cur_plat = queue.pop_front()
		for i in docked_pairs.size():
			var pair: Dictionary = docked_pairs[i]
			var lp = pair["leader_unit"]["platform"]
			var fp = pair["follower_unit"]["platform"]
			if lp == cur_plat and not visited.has(fp):
				visited.append(fp)
				queue.append(fp)
			elif fp == cur_plat and not visited.has(lp):
				var new_leader: Dictionary = pair["follower_unit"]
				var new_follower: Dictionary = pair["leader_unit"]
				var old_lp = pair["leader_port"]
				var old_fp = pair["follower_port"]
				var ls = new_leader["shuttle"]
				var fs = new_follower["shuttle"]
				pair["leader_unit"] = new_leader
				pair["follower_unit"] = new_follower
				pair["leader_port"] = old_fp
				pair["follower_port"] = old_lp
				pair["rel_pos"] = (fs.global_position - ls.global_position).rotated(-ls.global_rotation)
				pair["rel_rot"] = wrapf(fs.global_rotation - ls.global_rotation, -PI, PI)
				docked_pairs[i] = pair
				visited.append(lp)
				queue.append(lp)

func _open_filter_window(entry) -> void:
	if entry == null:
		return
	if filter_window == null:
		filter_window = FilterWindowScript.new()
		filter_window.name = "FilterWindow"
		window_layer.add_child(filter_window)
		filter_window.position = Vector2(460, 140)
		filter_window.close_requested.connect(func(): filter_window.hide())
	filter_window.setup(entry, registry)
	filter_window.show()
	window_layer.move_child(filter_window, -1)


# ---------------------------------------------------------------- admin spawner

func _toggle_admin_panel() -> void:
	if admin_panel == null:
		admin_panel = AdminPanelScript.new()
		admin_panel.name = "AdminPanel"
		window_layer.add_child(admin_panel)
		admin_panel.position = Vector2(16, 52)
		admin_panel.setup(registry)
		admin_panel.item_spawn_selected.connect(_arm_item_spawn)
		admin_panel.preset_spawn_selected.connect(_arm_preset_spawn)
		admin_panel.single_platform_spawn_requested.connect(spawn_new_single_plate_platform)
		admin_panel.asteroid_spawn_selected.connect(_arm_asteroid_spawn)
		admin_panel.spawn_cancelled.connect(_clear_spawn_mode)
		admin_panel.delete_mode_requested.connect(_toggle_delete_mode)
		admin_panel.close_requested.connect(_close_admin_panel)
		if hud != null:
			hud.set_admin_open(true)
		window_layer.move_child(admin_panel, -1)
		return
	if admin_panel.visible:
		_close_admin_panel()
	else:
		admin_panel.show()
		window_layer.move_child(admin_panel, -1)
		if hud != null:
			hud.set_admin_open(true)


func _close_admin_panel() -> void:
	if admin_panel != null:
		admin_panel.hide()
	_clear_spawn_mode()
	if hud != null:
		hud.set_admin_open(false)


func _arm_item_spawn(def_id: String) -> void:
	var entry = registry.create_entry(def_id)
	if entry == null:
		if hud != null:
			hud.show_status("Unknown item/module: %s" % def_id, Color(1.0, 0.4, 0.4))
		return
	_spawn_mode = "item"
	_spawn_def_id = def_id
	_spawn_entry = entry
	_spawn_preset_id = ""
	_spawn_asteroid_cfg = {}
	if world_input != null:
		world_input.set_process_input(false)
	if admin_panel != null:
		admin_panel.set_spawn_status("Place: %s" % entry.display_name, true)
	if hud != null:
		hud.show_status("Admin spawn: %s (LMB place, Q/E rotate, F flip, RMB/Esc cancel)" % entry.display_name, Color(0.45, 0.95, 0.65))


func _arm_preset_spawn(preset_id: String, force_static: bool) -> void:
	if registry.get_preset(preset_id).is_empty():
		return
	_spawn_mode = "preset"
	_spawn_preset_id = preset_id
	_spawn_preset_static = force_static
	_spawn_entry = null
	_spawn_def_id = ""
	_spawn_asteroid_cfg = {}
	if world_input != null:
		world_input.set_process_input(false)
	if admin_panel != null:
		admin_panel.set_spawn_status("Spawn preset: %s" % preset_id, true)
	if hud != null:
		hud.show_status("Admin spawn preset: %s (LMB in space, RMB/Esc cancel)" % preset_id, Color(0.45, 0.95, 0.65))


func _arm_asteroid_spawn(ore_id: String, radius: float, max_ore: int) -> void:
	_spawn_mode = "asteroid"
	_spawn_asteroid_cfg = {"ore_id": ore_id, "radius": radius, "max_ore": max_ore}
	_spawn_entry = null
	_spawn_def_id = ""
	_spawn_preset_id = ""
	if world_input != null:
		world_input.set_process_input(false)
	if admin_panel != null:
		admin_panel.set_spawn_status("Spawn asteroid: %s (r=%.0f)" % [ore_id, radius], true)
	if hud != null:
		hud.show_status("Admin spawn asteroid: %s (LMB in space, RMB/Esc cancel)" % ore_id, Color(0.45, 0.95, 0.65))


func _clear_spawn_mode() -> void:
	_spawn_mode = ""
	_spawn_entry = null
	_spawn_def_id = ""
	_spawn_preset_id = ""
	_spawn_preset_static = false
	_spawn_asteroid_cfg = {}
	if world_input != null:
		world_input.set_process_input(true)
	if admin_panel != null:
		admin_panel.set_spawn_status("Mode: idle", false)
	_clear_inv_spawn_highlight()
	if _spawn_preview != null:
		_spawn_preview.queue_redraw()


func _input(event: InputEvent) -> void:
	if _spawn_mode == "":
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			_clear_spawn_mode()
			get_viewport().set_input_as_handled()
			return
		if _spawn_mode == "item" and _spawn_entry != null:
			match event.keycode:
				KEY_Q:
					_spawn_entry.rotate_ccw()
					get_viewport().set_input_as_handled()
				KEY_E:
					_spawn_entry.rotate_cw()
					get_viewport().set_input_as_handled()
				KEY_F:
					_spawn_entry.flip()
					get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_clear_spawn_mode()
			get_viewport().set_input_as_handled()
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			if _spawn_mode == "item" or _spawn_mode == "delete":
				var inv_hit := _find_inventory_window_at_mouse()
				if not inv_hit.is_empty():
					var hit: Dictionary = inv_hit["hit"]
					if hit.get("zone", "") == "grid":
						if _spawn_mode == "item":
							_execute_inventory_spawn(inv_hit["window"], String(hit["inv"]), hit["cell"])
						else:
							_execute_inventory_delete(inv_hit["window"], String(hit["inv"]), hit["cell"])
						get_viewport().set_input_as_handled()
					return
			if get_viewport().gui_get_hovered_control() != null:
				return
			_execute_admin_spawn()
			get_viewport().set_input_as_handled()


func _find_platform_at_mouse() -> Dictionary:
	var mouse_world := get_global_mouse_position()
	for i in range(units.size() - 1, -1, -1):
		var u: Dictionary = units[i]
		var r = u["renderer"]
		var cell: Vector2i = r.global_to_cell(mouse_world)
		if r.in_platform(cell):
			return {"unit": u, "platform": u["platform"], "renderer": r, "cell": cell}
	return {}


func _execute_admin_spawn() -> void:
	var mouse_world := get_global_mouse_position()
	match _spawn_mode:
		"item":
			if _spawn_entry == null:
				return
			var target := _find_platform_at_mouse()
			if target.is_empty():
				if hud != null:
					hud.show_status("Hover over a platform grid to spawn item", Color(1.0, 0.6, 0.3))
				return
			var plat = target["platform"]
			var cell: Vector2i = target["cell"]
			if not plat.can_place_entry(_spawn_entry, cell):
				if hud != null:
					hud.show_status("Cannot place '%s' at %s (occupied or out of bounds)" % [_spawn_entry.display_name, cell], Color(1.0, 0.4, 0.4))
				return
			var orient: Dictionary = _spawn_entry.save_orientation()
			plat.place_entry(_spawn_entry, cell)
			var fresh = registry.create_entry(_spawn_def_id)
			if fresh != null:
				fresh.restore_orientation(orient)
				_spawn_entry = fresh
			else:
				_clear_spawn_mode()
		"preset":
			var preset: Dictionary = registry.get_preset(_spawn_preset_id)
			if preset.is_empty():
				return
			_spawn_counter += 1
			var make_static: bool = _spawn_preset_static or bool(preset.get("is_static", false))
			var uid := ("station_admin_%d" if make_static else "shuttle_admin_%d") % _spawn_counter
			var label := ("%s #%d" % [_spawn_preset_id, _spawn_counter])
			var spawned: Dictionary = _spawn_station(uid, label, _spawn_preset_id, mouse_world) if make_static else _spawn_shuttle(uid, label, _spawn_preset_id, mouse_world)
			if not spawned.is_empty():
				_refresh_hud_platforms()
				if hud != null:
					hud.show_status("Spawned %s at %s" % [label, mouse_world.round()], Color(0.45, 0.95, 0.65))
		"asteroid":
			_spawn_counter += 1
			var ore_id := String(_spawn_asteroid_cfg.get("ore_id", "iron_ore"))
			var rad := float(_spawn_asteroid_cfg.get("radius", 380.0))
			var amt := int(_spawn_asteroid_cfg.get("max_ore", 80))
			var a_name := "Asteroid_%s_%d" % [ore_id, _spawn_counter]
			_spawn_asteroid(a_name, mouse_world, rad, amt, ore_id)
			if hud != null:
				hud.show_status("Spawned %s (r=%.0f, ore=%d)" % [a_name, rad, amt], Color(0.45, 0.95, 0.65))
		"delete":
			_execute_world_delete(mouse_world)


func _refresh_hud_platforms() -> void:
	if hud == null:
		return
	var hud_items: Array = []
	for u in units:
		hud_items.append({"id": u["id"], "name": u["name"]})
	var sel_id := String(selected_unit.get("id", "")) if not selected_unit.is_empty() else ""
	hud.set_platforms(hud_items, sel_id)


func _draw_spawn_preview() -> void:
	if _spawn_mode == "":
		return
	var mouse_world := get_global_mouse_position()
	match _spawn_mode:
		"item":
			if _spawn_entry == null:
				return
			var target := _find_platform_at_mouse()
			if target.is_empty():
				_spawn_preview.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				var sz := Vector2(CELL_SIZE, CELL_SIZE)
				for off in _spawn_entry.shape.get_cells():
					var rect := Rect2(mouse_world + Vector2(off) * CELL_SIZE - sz * 0.5, sz)
					_spawn_preview.draw_rect(rect, Color(0.95, 0.25, 0.25, 0.35), true)
					_spawn_preview.draw_rect(rect, Color(1.0, 0.35, 0.35, 0.9), false, 2.0)
				return
			var plat = target["platform"]
			var r = target["renderer"]
			var cell: Vector2i = target["cell"]
			var ok: bool = plat.can_place_entry(_spawn_entry, cell)
			var fill := Color(0.2, 0.9, 0.35, 0.45) if ok else Color(0.95, 0.25, 0.25, 0.45)
			var border := Color(0.35, 1.0, 0.5, 0.95) if ok else Color(1.0, 0.35, 0.35, 0.95)
			_spawn_preview.draw_set_transform(r.global_position, r.global_rotation, Vector2.ONE)
			for off in _spawn_entry.get_cells_at(cell):
				var rect := Rect2(Vector2(off) * CELL_SIZE, Vector2(CELL_SIZE, CELL_SIZE))
				_spawn_preview.draw_rect(rect, fill, true)
				_spawn_preview.draw_rect(rect, border, false, 2.0)
			_spawn_preview.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"preset":
			var preset: Dictionary = registry.get_preset(_spawn_preset_id)
			if preset.is_empty():
				return
			var psize: Dictionary = preset.get("platform", {})
			var dims := Vector2(int(psize.get("width", 5)), int(psize.get("height", 7))) * CELL_SIZE
			var rect := Rect2(mouse_world - dims * 0.5, dims)
			_spawn_preview.draw_rect(rect, Color(0.35, 0.75, 1.0, 0.22), true)
			_spawn_preview.draw_rect(rect, Color(0.55, 0.85, 1.0, 0.9), false, 2.5)
		"asteroid":
			var rad := float(_spawn_asteroid_cfg.get("radius", 380.0))
			_spawn_preview.draw_circle(mouse_world, rad, Color(0.75, 0.65, 0.45, 0.16))
			_spawn_preview.draw_arc(mouse_world, rad, 0.0, TAU, 64, Color(0.95, 0.80, 0.50, 0.85), 2.5)
		"delete":
			_draw_delete_preview(mouse_world)


func _find_inventory_window_at_mouse() -> Dictionary:
	if window_layer == null:
		return {}
	var mouse_screen := get_viewport().get_mouse_position()
	var kids: Array = window_layer.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var c = kids[i]
		if c == admin_panel or not (c is Control) or not c.visible:
			continue
		if not c.has_method("hit_test") or not ("model" in c) or c.model == null:
			continue
		var hit: Dictionary = c.hit_test(mouse_screen)
		if not hit.is_empty():
			return {"window": c, "hit": hit}
	return {}


func _update_inv_spawn_highlight() -> bool:
	if _spawn_mode == "item" and _spawn_entry == null:
		_clear_inv_spawn_highlight()
		return false
	var inv_hit := _find_inventory_window_at_mouse()
	if inv_hit.is_empty():
		_clear_inv_spawn_highlight()
		return false
	var win = inv_hit["window"]
	var hit: Dictionary = inv_hit["hit"]
	if _hl_inv_win != null and _hl_inv_win != win and is_instance_valid(_hl_inv_win):
		_hl_inv_win.clear_highlight()
	if hit.get("zone", "") == "grid":
		var inv_name := String(hit["inv"])
		var cell: Vector2i = hit["cell"]
		if _spawn_mode == "item":
			var ok: bool = win.model.can_place(inv_name, _spawn_entry, cell)
			var col := Color(0.2, 0.9, 0.35) if ok else Color(0.95, 0.25, 0.25)
			win.set_highlight(inv_name, _spawn_entry.get_cells_at(cell), col)
			_hl_inv_win = win
		else:
			var entry = win.model.get_grid(inv_name).get_entry_at(cell)
			if entry != null:
				win.set_highlight(inv_name, entry.get_cells_at(entry.origin), Color(1.0, 0.25, 0.25))
				_hl_inv_win = win
			else:
				win.clear_highlight()
				_hl_inv_win = null
	else:
		if is_instance_valid(win):
			win.clear_highlight()
		_hl_inv_win = null
	return true


func _clear_inv_spawn_highlight() -> void:
	if _hl_inv_win != null and is_instance_valid(_hl_inv_win):
		_hl_inv_win.clear_highlight()
	_hl_inv_win = null


func _execute_inventory_spawn(win, inv_name: String, cell: Vector2i) -> void:
	if _spawn_entry == null or win == null or win.model == null:
		return
	var reason: String = win.model.get_reject_reason(inv_name, _spawn_entry, cell)
	if reason != "":
		if hud != null:
			hud.show_status("Cannot place '%s' in '%s': %s" % [_spawn_entry.display_name, inv_name, reason], Color(1.0, 0.4, 0.4))
		return
	var orient: Dictionary = _spawn_entry.save_orientation()
	win.model.place(inv_name, _spawn_entry, cell)
	if window_layer != null:
		window_layer.move_child(win, -1)
	var fresh = registry.create_entry(_spawn_def_id)
	if fresh != null:
		fresh.restore_orientation(orient)
		_spawn_entry = fresh
	else:
		_clear_spawn_mode()


# ---------------------------------------------------------------- admin delete mode

func _toggle_delete_mode() -> void:
	if _spawn_mode == "delete":
		_clear_spawn_mode()
		return
	_spawn_mode = "delete"
	_spawn_entry = null
	_spawn_def_id = ""
	_spawn_preset_id = ""
	_spawn_asteroid_cfg = {}
	if world_input != null:
		world_input.set_process_input(false)
	if admin_panel != null:
		admin_panel.set_spawn_status("DELETE: click target", true, true)
	if hud != null:
		hud.show_status("Admin DELETE: click item/module, empty platform cell, or asteroid (RMB/Esc cancel)", Color(1.0, 0.45, 0.45))


func _find_asteroid_at_point(world_pos: Vector2):
	for i in range(asteroids.size() - 1, -1, -1):
		var ast = asteroids[i]
		if is_instance_valid(ast) and world_pos.distance_to(ast.global_position) <= ast.radius:
			return ast
	return null


func _resolve_world_delete_target(mouse_world: Vector2) -> Dictionary:
	var p_hit := _find_platform_at_mouse()
	if not p_hit.is_empty():
		var plat = p_hit["platform"]
		var r = p_hit["renderer"]
		var cell: Vector2i = p_hit["cell"]
		var module = plat.get_module_at(cell)
		var has_wire: bool = plat.wire_layer.has_wire(cell)
		if has_wire and (r.wire_view or module == null):
			return {"kind": "wire", "unit": p_hit["unit"], "platform": plat, "renderer": r, "cell": cell}
		if module != null:
			return {"kind": "entry", "unit": p_hit["unit"], "platform": plat, "renderer": r, "entry": module}
		return {"kind": "platform", "unit": p_hit["unit"], "platform": plat, "renderer": r}
	var ast = _find_asteroid_at_point(mouse_world)
	if ast != null:
		return {"kind": "asteroid", "asteroid": ast}
	return {}


func _draw_delete_preview(mouse_world: Vector2) -> void:
	var target := _resolve_world_delete_target(mouse_world)
	if target.is_empty():
		return
	var fill := Color(1.0, 0.2, 0.2, 0.42)
	var border := Color(1.0, 0.35, 0.35, 0.95)
	match String(target["kind"]):
		"wire":
			var r = target["renderer"]
			var cell: Vector2i = target["cell"]
			_spawn_preview.draw_set_transform(r.global_position, r.global_rotation, Vector2.ONE)
			var rect := Rect2(Vector2(cell) * CELL_SIZE, Vector2(CELL_SIZE, CELL_SIZE))
			_spawn_preview.draw_rect(rect, fill, true)
			_spawn_preview.draw_rect(rect, border, false, 2.0)
			_spawn_preview.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"entry":
			var r = target["renderer"]
			var entry = target["entry"]
			_spawn_preview.draw_set_transform(r.global_position, r.global_rotation, Vector2.ONE)
			for c in entry.get_cells_at(entry.origin):
				var rect := Rect2(Vector2(c) * CELL_SIZE, Vector2(CELL_SIZE, CELL_SIZE))
				_spawn_preview.draw_rect(rect, fill, true)
				_spawn_preview.draw_rect(rect, border, false, 2.0)
			_spawn_preview.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"platform":
			var r = target["renderer"]
			var plat = target["platform"]
			_spawn_preview.draw_set_transform(r.global_position, r.global_rotation, Vector2.ONE)
			var rect := Rect2(Vector2.ZERO, Vector2(plat.width, plat.height) * CELL_SIZE)
			_spawn_preview.draw_rect(rect, Color(1.0, 0.15, 0.15, 0.35), true)
			_spawn_preview.draw_rect(rect, border, false, 3.0)
			_spawn_preview.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"asteroid":
			var ast = target["asteroid"]
			_spawn_preview.draw_circle(ast.global_position, ast.radius, Color(1.0, 0.2, 0.2, 0.28))
			_spawn_preview.draw_arc(ast.global_position, ast.radius, 0.0, TAU, 64, border, 3.0)


func _execute_inventory_delete(win, inv_name: String, cell: Vector2i) -> void:
	if win == null or win.model == null:
		return
	var entry = win.model.get_grid(inv_name).get_entry_at(cell)
	if entry == null:
		return
	if _windows.has(entry.uid) and is_instance_valid(_windows[entry.uid]):
		_close_window(_windows[entry.uid], entry.uid)
	win.model.remove(inv_name, entry)
	win.clear_highlight()
	if _hl_inv_win == win:
		_hl_inv_win = null
	if hud != null:
		hud.show_status("Deleted '%s' from inventory" % entry.display_name, Color(1.0, 0.55, 0.45))


func _execute_world_delete(mouse_world: Vector2) -> void:
	var target := _resolve_world_delete_target(mouse_world)
	if target.is_empty():
		return
	match String(target["kind"]):
		"wire":
			var plat = target["platform"]
			var cell: Vector2i = target["cell"]
			plat.wire_layer.remove(cell)
			if hud != null:
				hud.show_status("Deleted wire at %s" % cell, Color(1.0, 0.55, 0.45))
		"entry":
			var plat = target["platform"]
			var entry = target["entry"]
			if _windows.has(entry.uid) and is_instance_valid(_windows[entry.uid]):
				_close_window(_windows[entry.uid], entry.uid)
			if active_docking_port == entry:
				active_docking_port = null
				if docking_window != null:
					docking_window.hide()
			plat.main_grid.remove(entry)
			if hud != null:
				hud.show_status("Deleted '%s'" % entry.display_name, Color(1.0, 0.55, 0.45))
		"platform":
			_delete_platform(target["unit"])
		"asteroid":
			var ast = target["asteroid"]
			var a_name := String(ast.name)
			asteroids.erase(ast)
			ast.queue_free()
			if hud != null:
				hud.show_status("Deleted asteroid '%s'" % a_name, Color(1.0, 0.55, 0.45))


func _delete_platform(unit: Dictionary) -> void:
	var plat = unit["platform"]
	var u_name := String(unit["name"])
	# Close any open inventory windows belonging to entries on this platform
	for e in plat.main_grid.get_entries():
		if _windows.has(e.uid) and is_instance_valid(_windows[e.uid]):
			_close_window(_windows[e.uid], e.uid)
		if active_docking_port == e:
			active_docking_port = null
			if docking_window != null:
				docking_window.hide()
	# Cancel active dockings and break docked pairs referencing this platform
	for i in range(active_dockings.size() - 1, -1, -1):
		var task: Dictionary = active_dockings[i]
		if task["leader_unit"] == unit or task["follower_unit"] == unit:
			if is_instance_valid(task["follower_unit"]["shuttle"]):
				task["follower_unit"]["shuttle"].docking_locked = false
			active_dockings.remove_at(i)
	for i in range(docked_pairs.size() - 1, -1, -1):
		var pair: Dictionary = docked_pairs[i]
		if pair["leader_unit"] == unit or pair["follower_unit"] == unit:
			_break_docked_pair(i, false)
	if world_input != null and world_input.has_method("remove_platform"):
		world_input.remove_platform(plat)
	units.erase(unit)
	if is_instance_valid(unit["root"]):
		unit["root"].queue_free()
	if selected_unit == unit:
		selected_unit = {}
		if pilot_window != null:
			pilot_window.hide()
		if not units.is_empty():
			_select_platform(units[0]["id"])
		elif camera != null:
			camera.clear_follow()
	_refresh_hud_platforms()
	if hud != null:
		hud.show_status("Deleted platform '%s'" % u_name, Color(1.0, 0.55, 0.45))


func _on_platform_hull_changed(plat) -> void:
	for u in units:
		if u["platform"] == plat:
			var r = u["renderer"]
			var s = u["shuttle"]
			var b: Rect2i = plat.get_bounds()
			var new_rend_pos: Vector2 = -(Vector2(b.position) + Vector2(b.size) * 0.5) * r.CELL_SIZE
			var delta_local: Vector2 = new_rend_pos - r.position
			if not delta_local.is_zero_approx():
				r.position = new_rend_pos
				var new_pos: Vector2 = s.global_position - delta_local.rotated(s.global_rotation)
				s.global_position = new_pos
				PhysicsServer2D.body_set_state(
					s.get_rid(),
					PhysicsServer2D.BODY_STATE_TRANSFORM,
					Transform2D(s.global_rotation, new_pos)
				)
			s.refresh_layout()
			if u == selected_unit and camera != null:
				camera.radius = _get_camera_radius(u)
				_update_camera_zoom_min(u)
				if camera.follow_target == null:
					camera.anchor = s.global_position
			break


## Creates a new 1-plate platform beside the currently selected unit.
func spawn_new_single_plate_platform() -> Dictionary:
	var base_pos := Vector2.ZERO
	var offset_x := 180.0
	if not selected_unit.is_empty():
		var ref_s = selected_unit["shuttle"]
		var ref_b: Rect2i = selected_unit["platform"].get_bounds()
		base_pos = ref_s.global_position
		offset_x = float(ref_b.size.x) * CELL_SIZE * 0.5 + 160.0
	var platform = PlatformModel.single_cell()
	var idx := units.size() + 1
	var id := "platform_%d" % idx
	var spawn_pos := base_pos + Vector2(offset_x, 0.0)

	var shuttle = ShuttleFlightScript.new()
	shuttle.name = id
	shuttle.position = spawn_pos
	add_child(shuttle)

	var renderer = GridRendererScript.new()
	renderer.name = "GridRenderer"
	shuttle.add_child(renderer)
	renderer.bind_platform(platform)
	var b: Rect2i = platform.get_bounds()
	renderer.position = -(Vector2(b.position) + Vector2(b.size) * 0.5) * renderer.CELL_SIZE
	shuttle.bind_platform(platform)

	var power := PowerNetwork.new()
	var ticker = SimTicker.new(platform, SimTicker.DEFAULT_TICK_RATE)
	ticker.add_system(power)
	ticker.add_system(AdjacencyRules.new())
	ticker.add_system(MiningSystem.new(registry, power, _resolve_laser_target))
	ticker.add_system(ProductionSystem.new(registry, power))
	ticker.add_system(ConveyorSystem.new())

	world_input.add_platform(platform, renderer)

	var unit := {
		"id": id,
		"name": "Platform %d" % idx,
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
	if hud != null:
		hud.show_status("Created %s (1 hull plate)" % unit["name"], Color(0.45, 0.9, 1.0))
	return unit
