extends RefCounted
## Generates contrasting pixel-art placeholder textures in code, so the project
## runs without any PNG on disk. One texture covers the whole footprint of a
## module/item (CELL_PX pixels per grid cell), drawn from GridEntry.base_rows
## and then flipped/rotated exactly like the shape (entry.flipped, entry.rot).
##
## Orientation aids (so Q/E/F are clearly visible):
##  - a WHITE triangle in the corner of the FIRST filled cell (row-major, base shape)
##  - a DARK square with a yellow dot in the corner of the LAST filled cell
##  - docking_port modules also get a bright docking bar + chevron on the TOP edge
##    (facing Vector2i.UP at rot = 0)
##  - conveyor modules get directional chevron(s) pointing UP at rot = 0
##  - modules with "ports" draw inward (green), outward (orange) or universal arrows
##
## Wires have their own textures (arms depend on the connection mask).
## Read-only data consumers only: no Node/scene dependencies.

const CELL_PX := 16

static var _cache: Dictionary = {}


## Texture for an entry in its CURRENT orientation.
static func get_entry_texture(entry) -> ImageTexture:
	if entry.layer == "wire":
		return get_wire_texture(0, bool(entry.get_meta("wire_enabled", true)))
	var key := "%s|%d|%s|%s" % [entry.def_id, int(entry.rot), str(entry.flipped), "/".join(entry.base_rows)]
	if _cache.has(key):
		return _cache[key]
	var belt_tier := 0
	if entry.has_tag("conveyor"):
		belt_tier = maxi(int(entry.def.get("conveyor", {}).get("capacity", 1)), 1)
	var img := _build_module_image(entry.base_rows, entry.color, entry.has_tag("docking_port"), entry.def.get("ports", []), belt_tier)
	if entry.flipped:
		img.flip_x()
	for i in int(entry.rot):
		img.rotate_90(CLOCKWISE)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Wire texture. mask: bit0 up, bit1 right, bit2 down, bit3 left (WireLayer).
static func get_wire_texture(mask: int, enabled: bool) -> ImageTexture:
	var key := "wire|%d|%s" % [mask, str(enabled)]
	if _cache.has(key):
		return _cache[key]
	var img := Image.create_empty(CELL_PX, CELL_PX, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var fill_col := Color(0.95, 0.86, 0.2) if enabled else Color(0.5, 0.5, 0.56)
	var line_col := Color(0.15, 0.1, 0.0) if enabled else Color(0.2, 0.1, 0.1)
	for r in _wire_rects(mask, 1):
		_fill(img, r, line_col)
	for r in _wire_rects(mask, 0):
		_fill(img, r, fill_col)
	if not enabled:
		_fill(img, Rect2i(7, 7, 2, 2), Color(0.9, 0.2, 0.2))
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Draws the display name inside the entry rect when it fits on one row of cells.
static func draw_label(ci: CanvasItem, entry, rect: Rect2, font_size: int = 11) -> void:
	var cells: Array = entry.shape.get_cells()
	if cells.is_empty():
		return
	var cell_px: float = rect.size.x / float(entry.shape.width)
	var c: Vector2i = cells[0]
	var run := 0
	while entry.shape.is_filled(c.x + run, c.y):
		run += 1
	var font := ThemeDB.fallback_font
	var text := String(entry.display_name)
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	if sz.x > run * cell_px - 6.0:
		return
	var pos := rect.position + Vector2(c) * cell_px + Vector2(4, font_size + 3)
	ci.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 3, Color(0, 0, 0, 0.9))
	ci.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


# ---------------------------------------------------------------- internals

static func _is_filled(rows: Array, x: int, y: int) -> bool:
	if y < 0 or y >= rows.size():
		return false
	var line := String(rows[y])
	if x < 0 or x >= line.length():
		return false
	return line[x] == "X" or line[x] == "#"


static func _fill(img: Image, rect: Rect2i, color: Color) -> void:
	var r := rect.intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
	if r.size.x > 0 and r.size.y > 0:
		img.fill_rect(r, color)


static func _wire_rects(mask: int, g: int) -> Array[Rect2i]:
	var rects: Array[Rect2i] = [Rect2i(5 - g, 5 - g, 6 + 2 * g, 6 + 2 * g)]
	if mask & 1:
		rects.append(Rect2i(6 - g, 0, 4 + 2 * g, 6))
	if mask & 2:
		rects.append(Rect2i(10, 6 - g, 6, 4 + 2 * g))
	if mask & 4:
		rects.append(Rect2i(6 - g, 10, 4 + 2 * g, 6))
	if mask & 8:
		rects.append(Rect2i(0, 6 - g, 6, 4 + 2 * g))
	return rects


static func _build_module_image(rows: Array, color: Color, is_docking_port: bool = false, ports: Array = [], belt_tier: int = 0) -> Image:
	var h := rows.size()
	var w := 0
	for r in rows:
		w = maxi(w, String(r).length())
	var img := Image.create_empty(maxi(w, 1) * CELL_PX, maxi(h, 1) * CELL_PX, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var first := Vector2i(-1, -1)
	var last := Vector2i(-1, -1)
	for cy in h:
		for cx in w:
			if not _is_filled(rows, cx, cy):
				continue
			if first.x < 0:
				first = Vector2i(cx, cy)
			last = Vector2i(cx, cy)
			_paint_cell(img, rows, cx, cy, color)
	if belt_tier > 0 and first.x >= 0:
		_draw_conveyor_chevrons(img, first.x, first.y, belt_tier)
	elif is_docking_port and first.x >= 0:
		var ox := first.x * CELL_PX
		var oy := first.y * CELL_PX
		_fill(img, Rect2i(ox + 1, oy + 0, CELL_PX - 2, 4), Color(0.06, 0.08, 0.12))
		_fill(img, Rect2i(ox + 2, oy + 0, CELL_PX - 4, 2), Color(1.0, 0.92, 0.25))
		_fill(img, Rect2i(ox + 5, oy + 2, 6, 2), Color(0.95, 0.98, 1.0))
		_fill(img, Rect2i(ox + 7, oy + 6, 2, 1), Color(1.0, 0.95, 0.4))
		_fill(img, Rect2i(ox + 6, oy + 7, 4, 1), Color(1.0, 0.95, 0.4))
		_fill(img, Rect2i(ox + 5, oy + 8, 6, 1), Color(0.95, 0.98, 1.0))
		_fill(img, Rect2i(ox + 7, oy + 9, 2, 3), Color(0.95, 0.98, 1.0))
	elif first.x >= 0:
		for py in 7:
			for px in 7:
				if px + py <= 5:
					img.set_pixel(first.x * CELL_PX + px, first.y * CELL_PX + py, Color.WHITE)
				elif px + py == 6:
					img.set_pixel(first.x * CELL_PX + px, first.y * CELL_PX + py, Color(0.05, 0.05, 0.1))
		_fill(img, Rect2i(last.x * CELL_PX + 10, last.y * CELL_PX + 10, 5, 5), Color(0.05, 0.05, 0.1))
		_fill(img, Rect2i(last.x * CELL_PX + 11, last.y * CELL_PX + 11, 2, 2), Color(1.0, 0.9, 0.2))
	if not ports.is_empty():
		_draw_ports(img, ports)
	return img


static func _draw_conveyor_chevrons(img: Image, cx: int, cy: int, tier: int) -> void:
	var ox := cx * CELL_PX
	var oy := cy * CELL_PX
	var col := Color(0.95, 0.92, 0.55) if tier <= 1 else Color(0.55, 0.96, 1.0)
	var rows_y: Array = [6] if tier <= 1 else [4, 9]
	for ry in rows_y:
		_fill(img, Rect2i(ox + 7, oy + ry, 2, 1), col)
		_fill(img, Rect2i(ox + 6, oy + ry + 1, 4, 1), col)
		_fill(img, Rect2i(ox + 5, oy + ry + 2, 2, 1), col)
		_fill(img, Rect2i(ox + 9, oy + ry + 2, 2, 1), col)
		_fill(img, Rect2i(ox + 4, oy + ry + 3, 2, 1), col)
		_fill(img, Rect2i(ox + 10, oy + ry + 3, 2, 1), col)


static func _draw_ports(img: Image, ports: Array) -> void:
	for p in ports:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var arr: Array = p.get("cell", [0, 0])
		if arr.size() < 2:
			continue
		var cx := int(arr[0])
		var cy := int(arr[1])
		var dir := String(p.get("dir", "up")).to_lower()
		var ptype := String(p.get("type", "universal")).to_lower()
		_draw_port_arrow(img, cx, cy, dir, ptype)


static func _set_edge_px(img: Image, cx: int, cy: int, dir: String, u: int, v: int, col: Color) -> void:
	# (u, v) is defined for the UP edge: u = across [0..15], v = depth inward from edge [0..4].
	var lx := u
	var ly := v
	match dir:
		"right":
			lx = CELL_PX - 1 - v
			ly = u
		"down":
			lx = CELL_PX - 1 - u
			ly = CELL_PX - 1 - v
		"left":
			lx = v
			ly = CELL_PX - 1 - u
	var px := cx * CELL_PX + lx
	var py := cy * CELL_PX + ly
	if px >= 0 and py >= 0 and px < img.get_width() and py < img.get_height():
		img.set_pixel(px, py, col)


static func _draw_port_arrow(img: Image, cx: int, cy: int, dir: String, ptype: String) -> void:
	var dark := Color(0.05, 0.06, 0.09)
	if ptype == "input":
		var col := Color(0.25, 0.95, 0.45)
		for u in range(5, 11):
			_set_edge_px(img, cx, cy, dir, u, 0, dark)
		for u in range(6, 10):
			_set_edge_px(img, cx, cy, dir, u, 1, col)
		for u in range(7, 9):
			_set_edge_px(img, cx, cy, dir, u, 2, col)
	elif ptype == "output":
		var col := Color(1.0, 0.62, 0.18)
		for u in range(5, 11):
			_set_edge_px(img, cx, cy, dir, u, 2, dark)
		for u in range(6, 10):
			_set_edge_px(img, cx, cy, dir, u, 1, col)
		for u in range(7, 9):
			_set_edge_px(img, cx, cy, dir, u, 0, col)
	else:
		var col_in := Color(0.25, 0.95, 0.45)
		var col_out := Color(1.0, 0.62, 0.18)
		for u in range(4, 7):
			_set_edge_px(img, cx, cy, dir, u, 1, col_in)
		_set_edge_px(img, cx, cy, dir, 5, 2, col_in)
		for u in range(9, 12):
			_set_edge_px(img, cx, cy, dir, u, 1, col_out)
		_set_edge_px(img, cx, cy, dir, 10, 0, col_out)


static func _paint_cell(img: Image, rows: Array, cx: int, cy: int, color: Color) -> void:
	var outline := color.darkened(0.65)
	var seam := color.darkened(0.2)
	var light := color.lightened(0.3)
	var has_left := _is_filled(rows, cx - 1, cy)
	var has_right := _is_filled(rows, cx + 1, cy)
	var has_top := _is_filled(rows, cx, cy - 1)
	var has_bottom := _is_filled(rows, cx, cy + 1)
	var last := CELL_PX - 1
	for py in CELL_PX:
		for px in CELL_PX:
			var c := color
			if (px * 7 + py * 13 + cx * 5 + cy * 3) % 11 == 0:
				c = color.lightened(0.08)
			if (px == 1 and not has_left) or (py == 1 and not has_top):
				c = light
			if (px == 0 and has_left) or (px == last and has_right) or (py == 0 and has_top) or (py == last and has_bottom):
				c = seam
			if (px == 0 and not has_left) or (px == last and not has_right) or (py == 0 and not has_top) or (py == last and has_bottom == false):
				c = outline
			img.set_pixel(cx * CELL_PX + px, cy * CELL_PX + py, c)
