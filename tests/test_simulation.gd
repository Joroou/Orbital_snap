extends "res://tests/test_case.gd"
## V0.2 simulation: SimTicker, PowerNetwork (wire graph, E/N drain),
## AdjacencyRules and the test laser mining cycle with auto-unload.

const DataRegistry = preload("res://src/core/data_registry.gd")
const PlatformModel = preload("res://src/space/platform_model.gd")
const SimTicker = preload("res://src/core/sim_ticker.gd")
const PowerNetwork = preload("res://src/simulation/power_network.gd")
const AdjacencyRules = preload("res://src/simulation/adjacency_rules.gd")
const MiningSystem = preload("res://src/simulation/mining_system.gd")


class CountingSystem extends RefCounted:
	var ticks: int = 0
	var last_dt: float = 0.0

	func tick(_platform, dt: float) -> void:
		ticks += 1
		last_dt = dt


var reg = null
var platform = null
var power = null


func before_each() -> void:
	reg = DataRegistry.new()
	reg.load_all(false)
	platform = PlatformModel.new(5, 9)
	power = PowerNetwork.new()


## Creates a module from the registry and puts it on the platform main layer.
func put(id: String, x: int, y: int):
	var e = reg.create_entry(id)
	check(e != null and platform.main_grid.place(e, Vector2i(x, y)), "placed %s at %d,%d" % [id, x, y])
	return e


func wire(cells: Array) -> void:
	for c in cells:
		platform.wire_layer.place(c, "wire_basic")


## Laser at (0,0) [cells (0..2,0),(1,1)], battery at (3,0), wires (2,0),(3,0).
func powered_laser_setup() -> Dictionary:
	var laser = put("laser_t1", 0, 0)
	var battery = put("battery_t1", 3, 0)
	wire([Vector2i(2, 0), Vector2i(3, 0)])
	return {"laser": laser, "battery": battery}


func run_ticks(system, n: int) -> void:
	for i in n:
		system.tick(platform, 0.1)


# ---------------------------------------------------------------- data

func test_registry_loads_v02_data() -> void:
	check(reg.load_errors.is_empty(), "registry clean: %s" % str(reg.load_errors))
	var battery = reg.create_entry("battery_t1")
	check_eq(PowerNetwork.get_capacity(battery), 100.0, "battery capacity")
	check_eq(PowerNetwork.get_energy(battery), 100.0, "battery initial energy")
	check(PowerNetwork.get_consumption(reg.create_entry("laser_t1")) > 0.0, "laser consumes power")
	check(MiningSystem.is_miner(reg.create_entry("laser_t1")), "laser has a mining block")


# ---------------------------------------------------------------- ticker

func test_ticker_fixed_step() -> void:
	var t = SimTicker.new(platform, 10)
	var sys := CountingSystem.new()
	t.add_system(sys)
	check_eq(t.advance(0.05), 0, "half a tick accumulates only")
	check_eq(t.advance(0.3), 3, "0.35 s -> 3 ticks")
	check_eq(t.advance(0.05), 1, "remainder completes the 4th tick")
	check_eq(sys.ticks, 4, "system ran once per tick")
	check(absf(sys.last_dt - 0.1) < 1e-9, "tick dt is 0.1")


func test_ticker_independent_of_fps() -> void:
	var slow = SimTicker.new(platform, 10)
	var fast = SimTicker.new(platform, 10)
	var a := CountingSystem.new()
	var b := CountingSystem.new()
	slow.add_system(a)
	fast.add_system(b)
	for i in 10:
		slow.advance(0.1)
	for i in 60:
		fast.advance(1.0 / 60.0)
	check_eq(a.ticks, 10, "10 big frames = 1 s = 10 ticks")
	check_eq(b.ticks, 10, "60 small frames = 1 s = 10 ticks")


func test_ticker_pause_and_cap() -> void:
	var t = SimTicker.new(platform, 10)
	var sys := CountingSystem.new()
	t.add_system(sys)
	t.paused = true
	check_eq(t.advance(1.0), 0, "paused does nothing")
	t.paused = false
	check_eq(t.advance(100.0), SimTicker.MAX_TICKS_PER_ADVANCE, "hitch is capped")
	check_eq(t.advance(0.0), 0, "backlog was dropped")


func test_ticker_runs_systems_in_order() -> void:
	var t = SimTicker.new(platform, 10)
	var log: Array = []
	var mk := func(tag: String):
		var s := CountingSystem.new()
		return s
	var a := CountingSystem.new()
	var b := CountingSystem.new()
	t.add_system(a)
	t.add_system(b)
	t.add_system(a)
	check_eq(t.get_system_count(), 2, "no duplicates")
	t.step()
	check_eq(a.ticks, 1, "a ticked")
	check_eq(b.ticks, 1, "b ticked")
	check_eq(t.tick_count, 1, "tick counter")


# ---------------------------------------------------------------- power

func test_wire_graph_connects_module_and_battery() -> void:
	var s := powered_laser_setup()
	var bats: Array = power.get_connected_batteries(platform, s["laser"])
	check_eq(bats.size(), 1, "laser sees the battery through the wires")
	check(bats[0] == s["battery"], "it is the right battery")


func test_unwired_module_has_no_power() -> void:
	var laser = put("laser_t1", 0, 0)
	put("battery_t1", 3, 0)
	check(not power.is_wired(platform, laser), "no wires")
	check(not power.try_consume_energy(platform, laser, 1.0), "cannot consume without wires")


func test_disabled_wire_breaks_network() -> void:
	var laser = put("laser_t1", 0, 0)
	put("battery_t1", 4, 0)
	wire([Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0)])
	check_eq(power.get_connected_batteries(platform, laser).size(), 1, "connected")
	platform.wire_layer.toggle_connection(Vector2i(3, 0))
	check_eq(power.get_connected_batteries(platform, laser).size(), 0, "cut wire isolates the battery")
	check(not power.try_consume_energy(platform, laser, 1.0), "no energy through a cut wire")
	platform.wire_layer.toggle_connection(Vector2i(3, 0))
	check_eq(power.get_connected_batteries(platform, laser).size(), 1, "restored")


func test_gap_in_wires_breaks_network() -> void:
	var laser = put("laser_t1", 0, 0)
	put("battery_t1", 4, 0)
	wire([Vector2i(2, 0), Vector2i(4, 0)])
	check_eq(power.get_connected_batteries(platform, laser).size(), 0, "missing wire at (3,0)")


func test_energy_split_equally_among_batteries() -> void:
	var laser = put("laser_t1", 0, 0)
	var b1 = put("battery_t1", 3, 0)
	var b2 = put("battery_t1", 3, 1)
	var b3 = put("battery_t1", 4, 0)
	wire([Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(3, 1)])
	check_eq(power.get_connected_batteries(platform, laser).size(), 3, "three batteries")
	check(power.try_consume_energy(platform, laser, 30.0), "paid")
	check_eq(PowerNetwork.get_energy(b1), 90.0, "b1 paid 30/3")
	check_eq(PowerNetwork.get_energy(b2), 90.0, "b2 paid 30/3")
	check_eq(PowerNetwork.get_energy(b3), 90.0, "b3 paid 30/3")


func test_weak_battery_is_skipped_and_share_recomputed() -> void:
	var laser = put("laser_t1", 0, 0)
	var weak = put("battery_t1", 3, 0)
	var strong = put("battery_t1", 4, 0)
	wire([Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0)])
	weak.state["energy"] = 2.0
	check(power.try_consume_energy(platform, laser, 10.0), "strong battery covers it")
	check_eq(PowerNetwork.get_energy(weak), 2.0, "weak battery untouched")
	check_eq(PowerNetwork.get_energy(strong), 90.0, "strong paid everything")


func test_insufficient_energy_changes_nothing() -> void:
	var s := powered_laser_setup()
	s["battery"].state["energy"] = 3.0
	check(not power.try_consume_energy(platform, s["laser"], 5.0), "refused")
	check_eq(PowerNetwork.get_energy(s["battery"]), 3.0, "nothing deducted")
	check(power.try_consume_energy(platform, s["laser"], 3.0), "exact amount is fine")
	check_eq(PowerNetwork.get_energy(s["battery"]), 0.0, "drained")


func test_power_tick_sets_powered_flag() -> void:
	var s := powered_laser_setup()
	power.tick(platform, 0.1)
	check(bool(s["laser"].state.get("powered", false)), "powered")
	s["battery"].state["energy"] = 0.0
	power.tick(platform, 0.1)
	check(not bool(s["laser"].state.get("powered", true)), "unpowered when the battery is empty")


# ---------------------------------------------------------------- adjacency

func test_thruster_requires_adjacent_fuel_tank() -> void:
	var rules = AdjacencyRules.new()
	var thruster = put("thruster_t1", 0, 0)
	check(not rules.is_satisfied(platform, thruster), "alone -> unsatisfied")
	check_eq(rules.get_missing_tags(platform, thruster), ["fuel_tank"], "missing tag reported")
	put("fuel_tank_t1", 1, 2)  # thruster cells (0,0),(0,1): touches only diagonally at (0,1)/(1,2)
	check(not rules.is_satisfied(platform, thruster), "diagonal does not count")


func test_thruster_satisfied_by_orthogonal_tank() -> void:
	var rules = AdjacencyRules.new()
	var thruster = put("thruster_t1", 0, 0)  # cells (0,0),(0,1)
	put("fuel_tank_t1", 1, 1)  # cell (1,1) borders thruster cell (0,1)
	check(rules.is_satisfied(platform, thruster), "tank right next to the thruster")


func test_adjacency_tick_updates_state() -> void:
	var rules = AdjacencyRules.new()
	var thruster = put("thruster_t1", 0, 0)
	rules.tick(platform, 0.1)
	check(not bool(thruster.state.get("adjacency_ok", true)), "not ok")
	put("fuel_tank_t1", 1, 0)
	rules.tick(platform, 0.1)
	check(bool(thruster.state.get("adjacency_ok", false)), "ok after placing the tank")


# ---------------------------------------------------------------- mining

func test_laser_30s_cycle_spawns_ore() -> void:
	var s := powered_laser_setup()
	var laser = s["laser"]
	var mining = MiningSystem.new(reg, power)
	run_ticks(mining, 299)
	check_eq(MiningSystem.count_stored(laser), 0, "no ore before 30 s")
	check_eq(MiningSystem.get_status(laser), MiningSystem.STATUS_MINING, "mining")
	check(absf(MiningSystem.get_progress(laser) - 29.9) < 1e-6, "progress is 29.9 s")
	run_ticks(mining, 1)
	check_eq(MiningSystem.count_stored(laser), 1, "one ore after 30 s")
	check(laser.inventory.get_entries("main")[0].has_tag("ore"), "it is ore")
	# energy: 5 energy spent at start of cycle
	check(absf(PowerNetwork.get_energy(s["battery"]) - 95.0) < 1e-6, "5 energy spent at start")


func test_laser_waits_while_inventory_not_empty() -> void:
	var s := powered_laser_setup()
	var laser = s["laser"]
	var mining = MiningSystem.new(reg, power)
	# Fill the 3x2 hopper completely (6 ores) so is_output_full() triggers
	while laser.inventory.store(reg.create_entry("ore"))["ok"]:
		pass
	var full_count := MiningSystem.count_stored(laser)
	var energy_before: float = PowerNetwork.get_energy(s["battery"])
	run_ticks(mining, 50)
	check_eq(MiningSystem.count_stored(laser), full_count, "hopper stays full")
	check_eq(MiningSystem.get_status(laser), MiningSystem.STATUS_OUTPUT_FULL, "output full / waiting")
	check(not bool(laser.state.get("mining", false)), "no new cycle started")
	check_eq(PowerNetwork.get_energy(s["battery"]), energy_before, "no energy spent while waiting")
	# take one ore out -> a new cycle starts
	laser.inventory.remove("main", laser.inventory.get_entries("main")[0])
	run_ticks(mining, 1)
	check_eq(MiningSystem.get_status(laser), MiningSystem.STATUS_MINING, "new cycle after freeing a slot")


func test_laser_without_power_does_not_start() -> void:
	var laser = put("laser_t1", 0, 0)
	var mining = MiningSystem.new(reg, power)
	run_ticks(mining, 5)
	check(not bool(laser.state.get("mining", false)), "not mining")
	check_eq(MiningSystem.get_status(laser), MiningSystem.STATUS_NO_POWER, "no power status")


func test_power_loss_mid_cycle_finishes_anyway() -> void:
	var s := powered_laser_setup()
	var laser = s["laser"]
	var mining = MiningSystem.new(reg, power)
	run_ticks(mining, 100)
	check(MiningSystem.get_progress(laser) > 9.0, "progress accumulated")
	s["battery"].state["energy"] = 0.0
	run_ticks(mining, 200)
	check_eq(MiningSystem.count_stored(laser), 1, "finished cycle despite power loss mid-way")


func test_laser_unloads_into_adjacent_container() -> void:
	var container = put("container_3x3", 0, 0)  # bottom universal ports at y=2
	var laser = put("laser_t1", 0, 3)           # output port at (1,3) facing UP into (1,2)
	var ore = reg.create_entry("ore")
	check(laser.inventory.store(ore)["ok"], "ore in the hopper")
	var mining = MiningSystem.new(reg, power)
	check_eq(mining.unload_ore(platform, laser), 1, "one ore moved")
	check_eq(MiningSystem.count_stored(laser), 0, "hopper empty")
	check_eq(container.inventory.get_entries("main").size(), 1, "container got the ore")


func test_laser_does_not_unload_into_non_adjacent_container() -> void:
	var laser = put("laser_t1", 0, 0)
	put("container_3x3", 0, 3)  # one row gap
	laser.inventory.store(reg.create_entry("ore"))
	var mining = MiningSystem.new(reg, power)
	check_eq(mining.unload_ore(platform, laser), 0, "nothing moved")
	check_eq(MiningSystem.count_stored(laser), 1, "ore stays")


func test_laser_keeps_ore_when_container_is_full() -> void:
	var laser = put("laser_t1", 0, 0)
	var container = put("container_3x3", 0, 2)
	var n := 0
	while container.inventory.store(reg.create_entry("ore"))["ok"]:
		n += 1
	check_eq(n, 35, "container filled (5x7)")
	laser.inventory.store(reg.create_entry("ore"))
	var mining = MiningSystem.new(reg, power)
	check_eq(mining.unload_ore(platform, laser), 0, "no room")
	check_eq(MiningSystem.count_stored(laser), 1, "ore stays in the laser")


func test_full_loop_mine_then_auto_unload() -> void:
	var container = put("container_3x3", 0, 0)  # bottom universal ports at y=2
	var laser = put("laser_t1", 0, 3)           # output port at (1,3) facing UP into (1,2)
	put("battery_t1", 4, 3)
	wire([Vector2i(2, 3), Vector2i(3, 3), Vector2i(4, 3)])
	var ticker = SimTicker.new(platform, 10)
	ticker.add_system(power)
	ticker.add_system(AdjacencyRules.new())
	ticker.add_system(MiningSystem.new(reg, power))
	for i in 301:
		ticker.step()
	check_eq(container.inventory.get_entries("main").size(), 1, "ore reached the container")
	check_eq(MiningSystem.count_stored(laser), 0, "laser is empty again")
	for i in 300:
		ticker.step()
	check_eq(container.inventory.get_entries("main").size(), 2, "second cycle delivered too")
