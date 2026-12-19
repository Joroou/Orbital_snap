extends RefCounted
## Pure docking geometry and rule helpers (V0.5). ZERO Node/UI dependencies.
##
## A docking port occupies 1x1 cell on the main layer and has a docking face
## pointing UP (Vector2i.UP) at rot = 0, rotating clockwise with Q/E just like
## placeholder_textures.gd draws the yellow clamping bar.
##
## When two platforms dock flush along their edges, ALL orthogonally adjacent
## cell pairs along the touching seam are computed via an exact integer rigid
## grid transform so wires, containers, adjacency rules and future conveyors
## work across both platforms as if they were one grid.

const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const DEFAULT_RANGE_CELLS := 1.0
const DEFAULT_COOLDOWN := 3.0
const DEFAULT_CELL_SIZE := 32.0


## Docking face direction of a port in grid space.
## Base orientation (rot = 0): UP. Each step rotates 90 degrees clockwise.
static func port_dir(rot: int) -> Vector2i:
	return rotate_vec(Vector2i.UP, rot)


## Rotates an integer grid vector clockwise by 'steps' quarter turns.
static func rotate_vec(v: Vector2i, steps: int) -> Vector2i:
	var out := v
	for i in posmod(steps, 4):
		out = Vector2i(-out.y, out.x)
	return out


## True when the port's docking face points directly into open space (not a hull cell).
static func is_port_on_edge(platform, entry) -> bool:
	if platform == null or entry == null or not entry.has_tag("docking_port"):
		return false
	var outside: Vector2i = entry.origin + port_dir(entry.rot)
	return not platform.is_hull_cell(outside)


## All orthogonally adjacent real hull cell pairs along the seam where B touches A.
## Each item: {"cell_a": Vector2i, "cell_b": Vector2i}.
static func compute_seam_pairs_for_platforms(
		plat_a, cell_a: Vector2i, dir_a: Vector2i,
		plat_b, cell_b: Vector2i, dir_b: Vector2i) -> Array:
	var out: Array = []
	var steps := align_rot_steps(dir_a, dir_b)
	var anchor_b_in_a := cell_a + dir_a
	for cb in plat_b.get_hull_cells():
		var ca_equiv := anchor_b_in_a + rotate_vec(cb - cell_b, steps)
		for d in DIRS:
			var ca := ca_equiv + d
			if plat_a.is_hull_cell(ca):
				out.append({"cell_a": ca, "cell_b": cb})
	return out


## Pairwise SAT overlap check between greedy-meshed hull rectangles of two platforms.
## Allows ships to enter empty cutouts/bays without false collisions.
static func shapes_overlap_sat(
		pos_a: Vector2, rot_a: float, rects_a: Array, bounds_a: Rect2i,
		pos_b: Vector2, rot_b: float, rects_b: Array, bounds_b: Rect2i,
		cell_size: float = DEFAULT_CELL_SIZE, margin: float = -0.5) -> bool:
	var center_a := Vector2(bounds_a.position) + Vector2(bounds_a.size) * 0.5
	var center_b := Vector2(bounds_b.position) + Vector2(bounds_b.size) * 0.5
	for ra in rects_a:
		var ra_c := (Vector2(ra.position) + Vector2(ra.size) * 0.5 - center_a) * cell_size
		var world_a := pos_a + ra_c.rotated(rot_a)
		var size_a := Vector2(ra.size) * cell_size
		for rb in rects_b:
			var rb_c := (Vector2(rb.position) + Vector2(rb.size) * 0.5 - center_b) * cell_size
			var world_b := pos_b + rb_c.rotated(rot_b)
			var size_b := Vector2(rb.size) * cell_size
			if rects_overlap_sat(world_a, rot_a, size_a, world_b, rot_b, size_b, margin):
				return true
	return false


## Sweeps a moving platform's greedy-meshed hull rects from start to end
## and checks SAT against an obstacle platform's hull rects.
static func path_intersects_shapes(
		start_pos: Vector2, start_rot: float, end_pos: Vector2, end_rot: float,
		rects_mover: Array, bounds_mover: Rect2i,
		obs_pos: Vector2, obs_rot: float, rects_obs: Array, bounds_obs: Rect2i,
		cell_size: float = DEFAULT_CELL_SIZE, steps: int = 8, margin: float = -0.5) -> bool:
	var count := maxi(steps, 1)
	for i in range(1, count + 1):
		var t := float(i) / float(count)
		var p := start_pos.lerp(end_pos, t)
		var r := lerp_angle(start_rot, end_rot, t)
		if shapes_overlap_sat(p, r, rects_mover, bounds_mover, obs_pos, obs_rot, rects_obs, bounds_obs, cell_size, margin):
			return true
	return false


static func get_port_range_cells(entry) -> float:
	if entry == null:
		return DEFAULT_RANGE_CELLS
	return float(entry.def.get("docking", {}).get("range_cells", DEFAULT_RANGE_CELLS))


static func get_port_cooldown(entry) -> float:
	if entry == null:
		return DEFAULT_COOLDOWN
	return float(entry.def.get("docking", {}).get("cooldown", DEFAULT_COOLDOWN))


## Quarter-turn clockwise rotation applied to platform B so dir_b opposes dir_a.
static func align_rot_steps(dir_a: Vector2i, dir_b: Vector2i) -> int:
	var target := -dir_a
	for steps in 4:
		if rotate_vec(dir_b, steps) == target:
			return steps
	return 0


## Center of a grid cell in the platform body's local pixel coordinates.
static func cell_center_local(cell: Vector2i, grid_size: Vector2i, cell_size: float = DEFAULT_CELL_SIZE) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5) - Vector2(grid_size) * 0.5) * cell_size


## Center of the outer docking face of a port cell in the body's local pixel coordinates.
static func port_face_local(cell: Vector2i, dir: Vector2i, grid_size: Vector2i, cell_size: float = DEFAULT_CELL_SIZE) -> Vector2:
	return cell_center_local(cell, grid_size, cell_size) + Vector2(dir) * (cell_size * 0.5)


## World position and rotation platform B must adopt to dock flush with platform A.
static func compute_dock_transform(
		pos_a: Vector2, rot_a: float, size_a: Vector2i, cell_a: Vector2i, dir_a: Vector2i,
		size_b: Vector2i, cell_b: Vector2i, dir_b: Vector2i,
		cell_size: float = DEFAULT_CELL_SIZE) -> Dictionary:
	var steps := align_rot_steps(dir_a, dir_b)
	var target_rot_b := rot_a + float(steps) * PI * 0.5
	var target_b_cell_in_a := cell_center_local(cell_a + dir_a, size_a, cell_size).rotated(rot_a)
	var offset_b := cell_center_local(cell_b, size_b, cell_size).rotated(target_rot_b)
	return {
		"position": pos_a + target_b_cell_in_a - offset_b,
		"rotation": target_rot_b,
		"rot_steps": steps,
	}


## All orthogonally adjacent cell pairs along the exterior seam where B touches A.
## Each item: {"cell_a": Vector2i, "cell_b": Vector2i}.
static func compute_seam_pairs(
		size_a: Vector2i, cell_a: Vector2i, dir_a: Vector2i,
		size_b: Vector2i, cell_b: Vector2i, dir_b: Vector2i) -> Array:
	var out: Array = []
	var steps := align_rot_steps(dir_a, dir_b)
	var anchor_b_in_a := cell_a + dir_a
	for by in size_b.y:
		for bx in size_b.x:
			var cb := Vector2i(bx, by)
			var ca_equiv := anchor_b_in_a + rotate_vec(cb - cell_b, steps)
			for d in DIRS:
				var ca := ca_equiv + d
				if ca.x >= 0 and ca.y >= 0 and ca.x < size_a.x and ca.y < size_a.y:
					out.append({"cell_a": ca, "cell_b": cb})
	return out


## True if two oriented platform rectangles overlap (2D SAT).
## Negative margin slightly shrinks rects so flush edge-to-edge contact does NOT count as overlap.
static func rects_overlap_sat(
		pos_a: Vector2, rot_a: float, size_a: Vector2,
		pos_b: Vector2, rot_b: float, size_b: Vector2,
		margin: float = -0.5) -> bool:
	var half_a := Vector2(maxf(size_a.x * 0.5 + margin, 0.0), maxf(size_a.y * 0.5 + margin, 0.0))
	var half_b := Vector2(maxf(size_b.x * 0.5 + margin, 0.0), maxf(size_b.y * 0.5 + margin, 0.0))
	var ax := Vector2.RIGHT.rotated(rot_a)
	var ay := Vector2.DOWN.rotated(rot_a)
	var bx := Vector2.RIGHT.rotated(rot_b)
	var by := Vector2.DOWN.rotated(rot_b)
	var delta := pos_b - pos_a
	var axes: Array[Vector2] = [ax, ay, bx, by]
	for axis in axes:
		var dist := absf(delta.dot(axis))
		var ra := absf(ax.dot(axis)) * half_a.x + absf(ay.dot(axis)) * half_a.y
		var rb := absf(bx.dot(axis)) * half_b.x + absf(by.dot(axis)) * half_b.y
		if dist >= ra + rb:
			return false
	return true


## Sweeps a moving platform OBB from start to end and checks SAT against an obstacle platform.
static func path_intersects_obb(
		start_pos: Vector2, start_rot: float, end_pos: Vector2, end_rot: float, size_mover: Vector2,
		obs_pos: Vector2, obs_rot: float, obs_size: Vector2,
		steps: int = 8, margin: float = -0.5) -> bool:
	var count := maxi(steps, 1)
	for i in range(1, count + 1):
		var t := float(i) / float(count)
		var p := start_pos.lerp(end_pos, t)
		var r := lerp_angle(start_rot, end_rot, t)
		if rects_overlap_sat(p, r, size_mover, obs_pos, obs_rot, obs_size, margin):
			return true
	return false


## Center of a grid cell relative to the platform's bounds center (supports negative coords).
static func cell_center_local_bounds(cell: Vector2i, bounds: Rect2i, cell_size: float = DEFAULT_CELL_SIZE) -> Vector2:
	var center := Vector2(bounds.position) + Vector2(bounds.size) * 0.5
	return (Vector2(cell) + Vector2(0.5, 0.5) - center) * cell_size


## World position and rotation platform B must adopt to dock flush with platform A,
## accounting for arbitrary bounds.position (negative X/Y expansion).
static func compute_dock_transform_bounds(
		pos_a: Vector2, rot_a: float, bounds_a: Rect2i, cell_a: Vector2i, dir_a: Vector2i,
		bounds_b: Rect2i, cell_b: Vector2i, dir_b: Vector2i,
		cell_size: float = DEFAULT_CELL_SIZE) -> Dictionary:
	var steps := align_rot_steps(dir_a, dir_b)
	var target_rot_b := rot_a + float(steps) * PI * 0.5
	var target_b_cell_in_a := cell_center_local_bounds(cell_a + dir_a, bounds_a, cell_size).rotated(rot_a)
	var offset_b := cell_center_local_bounds(cell_b, bounds_b, cell_size).rotated(target_rot_b)
	return {
		"position": pos_a + target_b_cell_in_a - offset_b,
		"rotation": target_rot_b,
		"rot_steps": steps,
	}
