extends RefCounted
## Pure logic: transforms module-local port definitions into world grid
## coordinates and finds connected output -> input port pairs.
##
## Port definition format in JSON (on a module's "ports" array):
##   { "cell": [x, y], "dir": "up"|"right"|"down"|"left", "type": "input"|"output"|"universal" }
##
## Orientation follows TetrisShape / PlaceholderTextures exactly:
##   current = R^rot( F^flipped( base ) )

const TYPE_INPUT := "input"
const TYPE_OUTPUT := "output"
const TYPE_UNIVERSAL := "universal"

const DIR_MAP := {
	"up": Vector2i.UP,
	"right": Vector2i.RIGHT,
	"down": Vector2i.DOWN,
	"left": Vector2i.LEFT,
}


static func dir_from_string(s: String) -> Vector2i:
	return DIR_MAP.get(s.to_lower(), Vector2i.UP)


static func is_input_type(port_type: String) -> bool:
	return port_type == TYPE_INPUT or port_type == TYPE_UNIVERSAL


static func is_output_type(port_type: String) -> bool:
	return port_type == TYPE_OUTPUT or port_type == TYPE_UNIVERSAL


static func get_base_size(entry) -> Vector2i:
	if entry == null or entry.base_rows.is_empty():
		return Vector2i.ZERO
	var h: int = entry.base_rows.size()
	var w: int = 0
	for r in entry.base_rows:
		w = maxi(w, String(r).length())
	return Vector2i(w, h)


## Transforms a local cell + direction using entry.flipped and entry.rot.
static func transform_local_port(local_cell: Vector2i, local_dir: Vector2i, base_size: Vector2i, rot: int, flipped: bool) -> Dictionary:
	var c := local_cell
	var d := local_dir
	var w := base_size.x
	var h := base_size.y
	if flipped:
		c = Vector2i(w - 1 - c.x, c.y)
		d = Vector2i(-d.x, d.y)
	for _i in (rot % 4):
		c = Vector2i(h - 1 - c.y, c.x)
		d = Vector2i(-d.y, d.x)
		var old_w := w
		w = h
		h = old_w
	return {"cell": c, "dir": d}


## Returns all ports of `entry` in world grid coordinates:
##   { "cell": Vector2i, "dir": Vector2i, "target_cell": Vector2i, "type": String }
static func get_world_ports(entry) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if entry == null:
		return out
	var raw_ports: Array = entry.def.get("ports", [])
	if raw_ports.is_empty():
		return out
	var base_size := get_base_size(entry)
	for p in raw_ports:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var arr: Array = p.get("cell", [0, 0])
		if arr.size() < 2:
			continue
		var local_cell := Vector2i(int(arr[0]), int(arr[1]))
		var local_dir := dir_from_string(String(p.get("dir", "up")))
		var t := transform_local_port(local_cell, local_dir, base_size, int(entry.rot), bool(entry.flipped))
		var world_cell: Vector2i = entry.origin + t["cell"]
		var world_dir: Vector2i = t["dir"]
		out.append({
			"cell": world_cell,
			"dir": world_dir,
			"target_cell": world_cell + world_dir,
			"type": String(p.get("type", TYPE_UNIVERSAL)),
		})
	return out


## True if `entry` has an input or universal port on `world_cell` facing `required_dir`.
static func has_input_port_at(entry, world_cell: Vector2i, required_dir: Vector2i) -> bool:
	for p in get_world_ports(entry):
		if p["cell"] == world_cell and p["dir"] == required_dir and is_input_type(p["type"]):
			return true
	return false


## Returns unique neighboring modules that can receive items from any output/universal
## port of `source` (the neighbor must have a facing input/universal port).
static func get_connected_outputs(platform, source) -> Array:
	var targets: Array = []
	if platform == null or source == null:
		return targets
	for p in get_world_ports(source):
		if not is_output_type(p["type"]):
			continue
		var neighbor_cell: Vector2i = p["target_cell"]
		var neighbor = platform.get_module_at(neighbor_cell)
		if neighbor == null or neighbor == source:
			continue
		if has_input_port_at(neighbor, neighbor_cell, -p["dir"]):
			if not targets.has(neighbor):
				targets.append(neighbor)
	return targets

## Returns connected output targets across the same platform AND across docked seams:
##   { "platform": PlatformModel, "entry": GridEntry }
static func get_connected_output_links(platform, source) -> Array:
	var targets: Array = []
	if platform == null or source == null:
		return targets
	for p in get_world_ports(source):
		if not is_output_type(p["type"]):
			continue
		var neighbor_cell: Vector2i = p["target_cell"]
		var neighbor = platform.get_module_at(neighbor_cell)
		if neighbor != null and neighbor != source:
			if has_input_port_at(neighbor, neighbor_cell, -p["dir"]):
				_append_unique_link(targets, platform, neighbor)
		elif platform.has_method("get_seam_neighbor_cells"):
			for seam in platform.get_seam_neighbor_cells(p["cell"]):
				var remote_plat = seam.get("platform", null)
				var remote_cell: Vector2i = seam.get("cell", Vector2i(-1, -1))
				if remote_plat == null:
					continue
				var remote_entry = remote_plat.get_module_at(remote_cell)
				if remote_entry != null and remote_entry != source:
					# Check if remote entry has an input/universal port facing back into the seam.
					var req_dir: Vector2i = _get_seam_dir_to_local(remote_plat, platform, remote_cell, p["cell"])
					if has_input_port_at(remote_entry, remote_cell, req_dir):
						_append_unique_link(targets, remote_plat, remote_entry)
	return targets


static func _get_seam_dir_to_local(remote_plat, local_plat, remote_cell: Vector2i, local_cell: Vector2i) -> Vector2i:
	for link in remote_plat.get_dock_links():
		if link.get("remote_platform", null) != local_plat:
			continue
		for pair in link.get("seam_pairs", []):
			if pair["local_cell"] == remote_cell and pair["remote_cell"] == local_cell:
				return Vector2i(link.get("local_dir", Vector2i.UP))
	return Vector2i.UP


static func _append_unique_link(targets: Array, plat, entry) -> void:
	for t in targets:
		if t["platform"] == plat and t["entry"] == entry:
			return
	targets.append({"platform": plat, "entry": entry})
