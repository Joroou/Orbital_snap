extends RefCounted
## Pure logic: electric network of a platform.
##
## Modules live on the main layer; wires live on the lower WireLayer. A module
## is attached to the network of every enabled wire cell lying under any of its
## cells. Wires are traversed with a DFS over WireLayer.get_network(), which
## already respects toggled-off wires (a link needs BOTH wires enabled).
## Two modules share energy only when they touch the same wire network.
##
## Batteries are modules whose definition has 'energy_capacity'; their current
## charge is entry.state["energy"]. Consumers declare 'power_consumption'
## (energy per second) in their definition.
## ZERO Node/UI dependencies. Registered in SimTicker (tick()).


## Energy per second a module consumes (0 = not a consumer).
static func get_consumption(module) -> float:
	if module == null:
		return 0.0
	return float(module.def.get("power_consumption", 0.0))


static func is_battery(module) -> bool:
	return module != null and module.def.has("energy_capacity")


static func get_energy(battery) -> float:
	return float(battery.state.get("energy", 0.0))


static func get_capacity(battery) -> float:
	return float(battery.def.get("energy_capacity", 0.0))


## Set of wire cells (Vector2i -> true) electrically reachable from the module.
func get_connected_wire_cells(platform, module) -> Dictionary:
	var reach: Dictionary = {}
	if platform == null or module == null:
		return reach
	var wires = platform.wire_layer
	for c in module.get_cells_at(module.origin):
		if reach.has(c) or not wires.is_enabled(c):
			continue
		for n in wires.get_network(c):
			reach[n] = true
	return reach


## True if the module touches at least one enabled wire.
func is_wired(platform, module) -> bool:
	if platform == null or module == null:
		return false
	for c in module.get_cells_at(module.origin):
		if platform.wire_layer.is_enabled(c):
			return true
	return false


## All batteries (main-layer modules) wired to the same network as 'module'.
func get_connected_batteries(platform, module) -> Array:
	var out: Array = []
	if platform == null or module == null:
		return out
	var reach := get_connected_wire_cells(platform, module)
	if reach.is_empty():
		return out
	for e in platform.main_grid.get_entries():
		if e == module or not is_battery(e):
			continue
		for c in e.get_cells_at(e.origin):
			if reach.has(c):
				out.append(e)
				break
	return out


## {"energy": float, "capacity": float, "batteries": int} of the module's network.
func get_network_energy(platform, module) -> Dictionary:
	var total := 0.0
	var cap := 0.0
	var bats := get_connected_batteries(platform, module)
	for b in bats:
		total += get_energy(b)
		cap += get_capacity(b)
	return {"energy": total, "capacity": cap, "batteries": bats.size()}


## Equal-share payment plan for 'amount'. Returns {"ok": bool, "share": float,
## "batteries": Array}. Rule: the amount is divided equally (amount / N) among N
## connected batteries that can each pay their share; batteries that hold less
## than the share are left out and the share is recomputed for the rest.
func plan_consumption(platform, module, amount: float) -> Dictionary:
	var plan := {"ok": false, "share": 0.0, "batteries": []}
	if amount <= 0.0:
		plan["ok"] = true
		return plan
	var pool: Array = []
	for b in get_connected_batteries(platform, module):
		if get_energy(b) > 0.0:
			pool.append(b)
	while not pool.is_empty():
		var share: float = amount / float(pool.size())
		var able: Array = []
		for b in pool:
			if get_energy(b) + 1e-9 >= share:
				able.append(b)
		if able.size() == pool.size():
			plan["ok"] = true
			plan["share"] = share
			plan["batteries"] = pool
			return plan
		pool = able
	return plan


## Non-consuming check: could 'amount' be paid right now?
func can_supply(platform, module, amount: float) -> bool:
	return plan_consumption(platform, module, amount)["ok"]


## Deducts 'amount' from the connected batteries (amount / N each). Returns
## false and changes nothing if the network cannot pay.
func try_consume_energy(platform, module, amount: float) -> bool:
	var plan := plan_consumption(platform, module, amount)
	if not plan["ok"]:
		return false
	for b in plan["batteries"]:
		b.state["energy"] = maxf(get_energy(b) - float(plan["share"]), 0.0)
	return true


## SimTicker hook: refreshes state["powered"] of every consumer (can it pay its
## cycle/consumption cost?). Systems read it for tooltips/status.
func tick(platform, dt: float) -> void:
	if platform == null:
		return
	for e in platform.main_grid.get_entries():
		var cost := get_consumption(e)
		if cost > 0.0:
			# If the module is a miner, check against its full cycle cost or consumption cost.
			# For now, get_consumption(e) is the cycle cost (e.g. 5.0).
			e.state["powered"] = can_supply(platform, e, cost)
