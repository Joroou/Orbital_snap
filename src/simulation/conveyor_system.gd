extends RefCounted
## Pure logic: conveyor belts (T1 capacity 1, T2 capacity 2) and output-port
## transfers into connected conveyors/machines/containers.
##
## Items on a belt live directly in entry.state["items"] (Array of GridEntry).
## Every `interval_ticks` simulation ticks, each belt tries to push its front
## item forward, and non-laser output ports push available items into facing
## conveyors or machine input inventories.

const PortSystem = preload("res://src/simulation/port_system.gd")

const DEFAULT_INTERVAL_TICKS := 10
const ITEMS_KEY := "items"

var _tick_counter: int = 0


static func is_conveyor(entry) -> bool:
	return entry != null and entry.has_tag("conveyor")


static func get_capacity(belt) -> int:
	if belt == null:
		return 0
	return maxi(int(belt.def.get("conveyor", {}).get("capacity", 1)), 1)


static func get_items(belt) -> Array:
	if belt == null:
		return []
	if not belt.state.has(ITEMS_KEY):
		belt.state[ITEMS_KEY] = []
	return belt.state[ITEMS_KEY]


static func get_free_space(belt) -> int:
	return maxi(get_capacity(belt) - get_items(belt).size(), 0)


static func is_empty(belt) -> bool:
	return get_items(belt).is_empty()


## True if `item` can currently be inserted into a conveyor or module inventory.
static func can_accept_target(target) -> bool:
	if target == null:
		return false
	if is_conveyor(target):
		return get_free_space(target) > 0
	return target.has_inventory()


## Inserts `item` into a conveyor belt or into the target module's inventory
## (preferring "input" if the module has separate input/output inventories).
static func try_insert_item(target, item) -> bool:
	if target == null or item == null:
		return false
	if is_conveyor(target):
		if get_free_space(target) <= 0:
			return false
		if not accepts_item(target, item):
			return false
		get_items(target).append(item)
		return true
	if target.has_inventory():
		if target.inventory.has_inventory("input"):
			return target.inventory.auto_place("input", item)
		return bool(target.inventory.store(item)["ok"])
	return false


## Removes and returns the last item placed on a conveyor (for mouse pickup),
## or null if empty.
static func pop_last_item(belt):
	var items := get_items(belt)
	if items.is_empty():
		return null
	return items.pop_back()


## Restores an item onto the conveyor (used when a drag drop is cancelled).
static func push_back_item(belt, item) -> void:
	if belt != null and item != null:
		get_items(belt).append(item)


func tick(platform, _dt: float) -> void:
	if platform == null:
		return
	_tick_counter += 1
	if _tick_counter % DEFAULT_INTERVAL_TICKS != 0:
		return
	var moved := step_transfers(platform)
	if moved > 0:
		platform.main_grid.changed.emit()


## Runs one transfer wave across all conveyors and output ports on `platform`.
## Returns the total number of moved items.
func step_transfers(platform) -> int:
	var moved := 0
	var entries: Array = platform.main_grid.get_entries()

	# Snapshot so items do not teleport multiple belts in a single pulse.
	var belts_with_items: Array = []
	var output_sources: Array = []
	for e in entries:
		if is_conveyor(e):
			if not is_empty(e):
				belts_with_items.append(e)
		elif e.has_inventory() and not e.has_tag("laser"):
			output_sources.append(e)

	# 1. Conveyor -> connected conveyor / machine / container
	for belt in belts_with_items:
		moved += _transfer_from_belt(platform, belt)

	# 2. Machine/container output port -> connected conveyor / machine input
	for source in output_sources:
		moved += _transfer_from_module(platform, source)

	return moved


func _transfer_from_belt(platform, belt) -> int:
	var links: Array = PortSystem.get_connected_output_links(platform, belt)
	if links.is_empty():
		return 0
	var items := get_items(belt)
	var moved := 0
	for link in links:
		if items.is_empty():
			break
		var target_plat = link["platform"]
		var target = link["entry"]
		if not can_accept_target(target):
			continue
		var budget := get_free_space(target) if is_conveyor(target) else items.size()
		var sent := 0
		for _i in budget:
			if items.is_empty():
				break
			var item = items[0]
			if not try_insert_item(target, item):
				break
			items.pop_front()
			sent += 1
			moved += 1
		if sent > 0 and target_plat != platform:
			target_plat.main_grid.changed.emit()
	return moved


func _transfer_from_module(platform, source) -> int:
	var inv_name := ""
	if source.inventory.has_inventory("output"):
		inv_name = "output"
	elif source.is_container() and source.inventory.has_inventory("main"):
		inv_name = "main"
	else:
		return 0

	var links: Array = PortSystem.get_connected_output_links(platform, source)
	if links.is_empty():
		return 0

	var moved := 0
	var is_src_container: bool = source.is_container()
	for link in links:
		var target_plat = link["platform"]
		var target = link["entry"]
		if is_src_container and target.is_container():
			continue
		if not can_accept_target(target):
			continue
		var list: Array = source.inventory.get_entries(inv_name).duplicate()
		if list.is_empty():
			break
		var budget := get_free_space(target) if is_conveyor(target) else list.size()
		var sent := 0
		for item in list:
			if sent >= budget:
				break
			var old_pos: Vector2i = item.origin
			source.inventory.remove(inv_name, item)
			if try_insert_item(target, item):
				sent += 1
				moved += 1
			else:
				source.inventory.place(inv_name, item, old_pos)
		if sent > 0 and target_plat != platform:
			target_plat.main_grid.changed.emit()
	return moved

static func is_filter(entry) -> bool:
	return entry != null and entry.has_tag("conveyor_filter")


static func accepts_item(target, item) -> bool:
	if target == null or item == null:
		return false
	if is_filter(target):
		var allowed: Array = target.state.get("filter_ids", [])
		return allowed.has(item.def_id)
	return true
