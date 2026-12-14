extends RefCounted
## Fixed-timestep simulation ticker, decoupled from the frame rate.
##
## The owner (a Node in the main scene) calls advance(delta) every frame; the
## ticker converts real time into 0..N whole simulation ticks of 1/tick_rate
## seconds and runs every registered system once per tick, in registration order.
##
## A system is any object with:  tick(platform, dt: float) -> void
## (PowerNetwork, AdjacencyRules, MiningSystem, ...).
## ZERO Node/UI dependencies.

## Emitted after all systems ran for one tick.
signal ticked(dt: float, tick_index: int)

const DEFAULT_TICK_RATE := 10
## Safety valve after a long frame hitch: never run more than this many ticks
## in one advance() call (the remaining backlog is dropped).
const MAX_TICKS_PER_ADVANCE := 20
const EPSILON := 1e-9

var tick_rate: int = DEFAULT_TICK_RATE
## Duration of one tick in seconds.
var tick_dt: float = 1.0 / DEFAULT_TICK_RATE
## The platform (PlatformModel) handed to every system.
var platform = null
var tick_count: int = 0
var paused: bool = false
## Simulation speed multiplier (1.0 = real time).
var time_scale: float = 1.0

var _accumulator: float = 0.0
var _systems: Array = []


func _init(p_platform = null, p_tick_rate: int = DEFAULT_TICK_RATE) -> void:
	platform = p_platform
	tick_rate = maxi(p_tick_rate, 1)
	tick_dt = 1.0 / float(tick_rate)


func add_system(system) -> void:
	if system != null and not _systems.has(system):
		_systems.append(system)


func remove_system(system) -> void:
	_systems.erase(system)


func get_system_count() -> int:
	return _systems.size()


## Simulated seconds since the start.
func get_sim_time() -> float:
	return float(tick_count) * tick_dt


## Feeds real elapsed time. Returns how many ticks were executed.
func advance(delta: float) -> int:
	if paused or delta <= 0.0:
		return 0
	_accumulator += delta * time_scale
	var ran := 0
	while _accumulator + EPSILON >= tick_dt and ran < MAX_TICKS_PER_ADVANCE:
		_accumulator = maxf(_accumulator - tick_dt, 0.0)
		step()
		ran += 1
	if ran >= MAX_TICKS_PER_ADVANCE and _accumulator + EPSILON >= tick_dt:
		_accumulator = 0.0
	return ran


## Runs exactly one tick immediately (also used by tests and a future debug UI).
func step() -> void:
	tick_count += 1
	for s in _systems:
		s.tick(platform, tick_dt)
	ticked.emit(tick_dt, tick_count)
