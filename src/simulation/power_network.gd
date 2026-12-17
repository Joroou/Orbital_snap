extends RefCounted
## Pure logic: electric network of a platform (and any docked platforms via seam links).
##
## Modules live on the main layer; wires live on the lower WireLayer. A module
## is attached to the network of every enabled wire cell lying under any of its
## cells. Wires are traversed with a DFS across local neighbors AND across any
## docked seam cell pairs where BOTH wires are enabled.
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


## Traverses enabled wires across the platform and any docked platforms.
## Returns {platform -> {Vector2i -> true}}.
func get_connected_wire_map(platform, module) -> Dictionary:
	var seen_by_plat: Dictionary = {}
	if platform == null or module == null:
		return seen_by_plat
	var stack: Array = []
	for c in module.get_cells_at(module.origin):
		if platform.wire_layer.is_enabled(c):
			var bucket: Dictionary = seen_by_plat.get(platform, {})
			if not bucket.has(c):
				bucket[c] = true
				seen_by_plat[platform] = bucket
				stack.append({"platform": platform, "cell": c})
	while not stack.is_empty():
		var cur: Dictionary = stack.pop_back()
		var p = cur["platform"]
		var cell: Vector2i = cur["cell"]
		# Local orthogonal wire neighbors
		for n in p.wire_layer.get_connections(cell):
			var bucket_l: Dictionary = seen_by_plat.get(p, {})
			if not bucket_l.has(n):
				bucket_l[n] = true
				seen_by_plat[p] = bucket_l
				stack.append({"platform": p, "cell": n})
		# Cross-platform seam wire neighbors (V0.5)
		if p.has_method("get_seam_neighbor_cells"):
			for remote_info in p.get_seam_neighbor_cells(cell):
				var rp = remote_info["platform"]
				var rc: Vector2i = remote_info["cell"]
				if not rp.wire_layer.is_enabled(rc):
					continue
				var bucket_r: Dictionary = seen_by_plat.get(rp, {})
				if not bucket_r.has(rc):
					bucket_r[rc] = true
					seen_by_plat[rp] = bucket_r
					stack.append({"platform": rp, "cell": rc})
	return seen_by_plat


## Set of wire cells (Vector2i -> true) electrically reachable from the module on 'platform'.
func get_connected_wire_cells(platform, module) -> Dictionary:
	var by_plat := get_connected_wire_map(platform, module)
	return by_plat.get(platform, {})


## True if the module touches at least one enabled wire.
func is_wired(platform, module) -> bool:
	if platform == null or module == null:
		return false
	for c in module.get_cells_at(module.origin):
		if platform.wire_layer.is_enabled(c):
			return true
	return false


## All batteries (main-layer modules) wired to the same network as 'module',
## including batteries on docked platforms connected via seam wires.
func get_connected_batteries(platform, module) -> Array:
	var out: Array = []
	if platform == null or module == null:
		return out
	var by_plat := get_connected_wire_map(platform, module)
	if by_plat.is_empty():
		return out
	for p in by_plat.keys():
		var reach: Dictionary = by_plat[p]
		for e in p.main_grid.get_entries():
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
