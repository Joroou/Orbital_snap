extends RefCounted
## Pure logic: adjacency requirements between modules on the main layer,
## including modules across active docked seams (V0.5).
##
## A definition may contain "requires_adjacent": ["fuel_tank", ...]. Each listed
## tag must be carried by at least one OTHER module that shares an orthogonal
## cell border with the module. Result is cached in state["adjacency_ok"] and
## state["missing_adjacent"] (Array of missing tags) by tick().
## ZERO Node/UI dependencies.

const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]


## Distinct modules orthogonally touching 'module' on its platform or across a docked seam.
static func get_neighbors(platform, module) -> Array:
	var out: Array = []
	if platform == null or module == null:
		return out
	var own: Array[Vector2i] = module.get_cells_at(module.origin)
	for c in own:
		for d in DIRS:
			var n: Vector2i = c + d
			if own.has(n):
				continue
			var e = platform.main_grid.get_entry_at(n)
			if e != null and e != module and not out.has(e):
				out.append(e)
		# Cross-platform seam neighbors (V0.5)
		if platform.has_method("get_seam_neighbor_cells"):
			for remote_info in platform.get_seam_neighbor_cells(c):
				var rp = remote_info["platform"]
				var rc: Vector2i = remote_info["cell"]
				var re = rp.main_grid.get_entry_at(rc)
				if re != null and re != module and not out.has(re):
					out.append(re)
	return out


## Tags required by the definition that no adjacent module provides.
func get_missing_tags(platform, module) -> Array:
	var missing: Array = []
	if module == null:
		return missing
	var required: Array = module.def.get("requires_adjacent", [])
	if required.is_empty():
		return missing
	var neighbors := get_neighbors(platform, module)
	for tag in required:
		var found := false
		for n in neighbors:
			if n.has_tag(String(tag)):
				found = true
				break
		if not found:
			missing.append(tag)
	return missing


func is_satisfied(platform, module) -> bool:
	return get_missing_tags(platform, module).is_empty()


## Orthogonally adjacent modules that carry 'tag'.
func find_adjacent_with_tag(platform, module, tag: String) -> Array:
	var out: Array = []
	for n in get_neighbors(platform, module):
		if n.has_tag(tag):
			out.append(n)
	return out


## SimTicker hook: refreshes the cached adjacency state of every module.
func tick(platform, _dt: float) -> void:
	if platform == null:
		return
	for e in platform.main_grid.get_entries():
		if e.def.has("requires_adjacent"):
			var missing := get_missing_tags(platform, e)
			e.state["missing_adjacent"] = missing
			e.state["adjacency_ok"] = missing.is_empty()
