extends RefCounted
## Pure logic: laser mining loop (V0.4).
##
## ({duration, range, output, output_count}) and "power_consumption" (energy per cycle):
##   1. UNLOAD: ore found in the laser's inventories is pushed into any
##      orthogonally adjacent module tagged "container" or "conveyor".
##   2. START: when NOT mining, the laser's inventory is empty, a valid asteroid
##      is hit by the laser ray within range, and PowerNetwork can pay
##      'power_consumption', a cycle starts and energy is deducted once.
##   3. MINE: a running cycle progresses without further energy deductions.
##      If the laser loses contact with the asteroid, the cycle pauses and starts
##      a 5-second grace timer; if contact is not restored in 5s, the cycle resets.
##   4. After 'duration' seconds, ore is extracted from the asteroid and placed
##      into the laser's inventory (or pending if full).

const AdjacencyRules = preload("res://src/simulation/adjacency_rules.gd")

const PortSystem = preload("res://src/simulation/port_system.gd")

const ConveyorSystem = preload("res://src/simulation/conveyor_system.gd")

const STATUS_IDLE := "idle"
const STATUS_NO_TARGET := "no_target"
const STATUS_PAUSED := "paused"
const STATUS_MINING := "mining"
const STATUS_NO_POWER := "no_power"
const STATUS_OUTPUT_FULL := "output_full"
const TIME_EPSILON := 1e-6
const LOST_TARGET_TIMEOUT := 5.0
const DEFAULT_RANGE := 260.0
## Tags of modules a laser may unload into.
const OUTPUT_TAGS: Array[String] = ["container", "conveyor"]

## Provides create_entry(id) (normally a DataRegistry).
var registry = null
## PowerNetwork instance.
var power = null
## Optional Callable(platform, laser) -> {asteroid, origin, hit_point, distance} or {}.
var target_resolver: Callable = Callable()
var _adjacency = AdjacencyRules.new()


func _init(p_registry = null, p_power = null, p_target_resolver: Callable = Callable()) -> void:
	registry = p_registry
	power = p_power
	target_resolver = p_target_resolver


static func is_miner(module) -> bool:
	return module != null and module.def.has("mining")


static func get_duration(module) -> float:
	return float(module.def.get("mining", {}).get("duration", 30.0))


static func get_range(module) -> float:
	return float(module.def.get("mining", {}).get("range", DEFAULT_RANGE))


static func get_progress(module) -> float:
	return float(module.state.get("mining_progress", 0.0))


static func get_lost_timer(module) -> float:
	return float(module.state.get("mining_lost_timer", 0.0))


static func get_status(module) -> String:
	return String(module.state.get("mining_status", STATUS_IDLE))


## Number of entries stored in all inventories of the module.
static func count_stored(module) -> int:
	if module == null or module.inventory == null:
		return 0
	var n := 0
	for inv_name in module.inventory.get_names():
		n += module.inventory.get_grid(inv_name).get_entry_count()
	return n

static func is_output_full(laser) -> bool:
	if laser == null or laser.inventory == null:
		return true
	for inv_name in laser.inventory.get_names():
		var g = laser.inventory.get_grid(inv_name)
		for y in g.height:
			for x in g.width:
				if g.get_entry_at(Vector2i(x, y)) == null:
					return false
	return true



func tick(platform, dt: float) -> void:
	if platform == null:
		return
	for e in platform.main_grid.get_entries():
		if is_miner(e):
			tick_laser(platform, e, dt)


func tick_laser(platform, laser, dt: float) -> void:
	unload_ore(platform, laser)
	laser.state["beam_active"] = false

	# Finished earlier but the output did not fit: retry, never start a new cycle.
	if int(laser.state.get("pending_output", 0)) > 0:
		_deliver_pending(laser)
		if int(laser.state.get("pending_output", 0)) > 0:
			laser.state["mining_status"] = STATUS_OUTPUT_FULL
			return

	var target: Dictionary = {}
	if target_resolver.is_valid():
		target = target_resolver.call(platform, laser)
	var asteroid = target.get("asteroid", null)
	var has_valid_target: bool = asteroid != null and is_instance_valid(asteroid) and asteroid.ore > 0

	var cycle_cost: float = float(laser.def.get("power_consumption", 0.0))

	if not bool(laser.state.get("mining", false)):
		laser.state["mining_lost_timer"] = 0.0
		laser.state["mining_target"] = null
		if is_output_full(laser):
			laser.state["mining_status"] = STATUS_OUTPUT_FULL
			return
		if target_resolver.is_valid() and not has_valid_target:
			laser.state["mining_status"] = STATUS_NO_TARGET
			return
		if power == null or not power.try_consume_energy(platform, laser, cycle_cost):
			laser.state["mining_status"] = STATUS_NO_POWER
			return
		laser.state["mining"] = true
		laser.state["mining_progress"] = 0.0
		laser.state["mining_lost_timer"] = 0.0

	# Running cycle: if target is lost, pause and count down 5s grace timer.
	if target_resolver.is_valid() and not has_valid_target:
		var lost: float = get_lost_timer(laser) + dt
		laser.state["mining_lost_timer"] = lost
		laser.state["mining_target"] = null
		if lost + TIME_EPSILON >= LOST_TARGET_TIMEOUT:
			laser.state["mining"] = false
			laser.state["mining_progress"] = 0.0
			laser.state["mining_lost_timer"] = 0.0
			laser.state["mining_status"] = STATUS_NO_TARGET
		else:
			laser.state["mining_status"] = STATUS_PAUSED
		return

	# Target is in beam: reset lost timer and advance progress.
	laser.state["mining_lost_timer"] = 0.0
	laser.state["mining_target"] = asteroid
	if not target.is_empty():
		laser.state["beam_active"] = true
		laser.state["beam_origin"] = target.get("origin", Vector2.ZERO)
		laser.state["beam_hit"] = target.get("hit_point", Vector2.ZERO)

	laser.state["mining_progress"] = get_progress(laser) + dt
	laser.state["mining_status"] = STATUS_MINING
	if get_progress(laser) + TIME_EPSILON >= get_duration(laser):
		laser.state["mining"] = false
		laser.state["mining_progress"] = 0.0
		laser.state["mining_lost_timer"] = 0.0
		laser.state["beam_active"] = false
		laser.state["mining_target"] = null

		var want := maxi(int(laser.def["mining"].get("output_count", 1)), 1)
		var out_id := String(laser.def["mining"].get("output", "iron_ore"))
		var taken := want
		if asteroid != null and is_instance_valid(asteroid):
			if "ore_id" in asteroid and String(asteroid.ore_id) != "":
				out_id = String(asteroid.ore_id)
			taken = asteroid.extract_ore(want)
		laser.state["pending_output"] = taken
		laser.state["pending_ore_id"] = out_id
		_deliver_pending(laser)
		if int(laser.state["pending_output"]) > 0:
			laser.state["mining_status"] = STATUS_OUTPUT_FULL
		else:
			laser.state["mining_status"] = STATUS_IDLE


## Pushes every ore stored in the laser through its output port into any
## connected conveyor or module whose facing port is input or universal.
func unload_ore(platform, laser) -> int:
	if laser.inventory == null:
		return 0
	var targets: Array = []
	for n in PortSystem.get_connected_outputs(platform, laser):
		if ConveyorSystem.can_accept_target(n):
			targets.append(n)
	if targets.is_empty():
		return 0
	var moved := 0
	var touched_belt := false
	for inv_name in laser.inventory.get_names():
		for ore in laser.inventory.get_entries(inv_name).duplicate():
			if not ore.has_tag("ore"):
				continue
			var old_pos: Vector2i = ore.origin
			laser.inventory.remove(inv_name, ore)
			var stored := false
			for t in targets:
				if ConveyorSystem.try_insert_item(t, ore):
					stored = true
					if ConveyorSystem.is_conveyor(t):
						touched_belt = true
					break
			if stored:
				moved += 1
			else:
				laser.inventory.place(inv_name, ore, old_pos)
	if touched_belt:
		platform.main_grid.changed.emit()
	return moved


func _deliver_pending(laser) -> void:
	if registry == null or laser.inventory == null:
		return
	var default_id := String(laser.def["mining"].get("output", "iron_ore"))
	var out_id := String(laser.state.get("pending_ore_id", default_id))
	while int(laser.state.get("pending_output", 0)) > 0:
		var item = registry.create_entry(out_id)
		if item == null or not laser.inventory.store(item)["ok"]:
			return
		laser.state["pending_output"] = int(laser.state["pending_output"]) - 1
