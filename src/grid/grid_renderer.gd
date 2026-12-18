extends Node2D
## Renders a PlatformModel (main grid + wire layer) in the world.
## READ-ONLY view: it only reads the data models and redraws on their
## `changed` signals. It never mutates game state.
##
## Draw order (bottom -> top): frame/board, WIRE LAYER, modules, highlight.
## With wire_view = true the modules turn translucent so the wire layer under
## them becomes visible.

const PlaceholderTextures = preload("res://src/grid/placeholder_textures.gd")

## World pixels per grid cell (placeholder textures are 16 px/cell, drawn 2x).
const CELL_SIZE := 32
const COLOR_FRAME := Color(0.32, 0.36, 0.46)
const COLOR_CELL_A := Color(0.11, 0.14, 0.20)
const COLOR_CELL_B := Color(0.13, 0.17, 0.24)
const COLOR_WIRE_UNDERLAY := Color(0.05, 0.07, 0.10, 0.55)

var platform = null
## Translucent modules so the wire layer is visible beneath them.
var wire_view: bool = false:
	set(v):
		wire_view = v
		queue_redraw()

var _hl_cells: Array[Vector2i] = []
var _hl_color: Color = Color.TRANSPARENT


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


## Binds the renderer to a platform model and redraws whenever it changes.
func bind_platform(p_platform) -> void:
	platform = p_platform
	platform.main_grid.changed.connect(queue_redraw)
	platform.wire_layer.changed.connect(queue_redraw)
	queue_redraw()


# ---------------------------------------------------------------- geometry

func local_to_cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL_SIZE), floori(p.y / CELL_SIZE))


func cell_to_local(cell: Vector2i) -> Vector2:
	return Vector2(cell) * CELL_SIZE


func global_to_cell(p: Vector2) -> Vector2i:
	return local_to_cell(to_local(p))


func in_platform(cell: Vector2i) -> bool:
	return platform != null and cell.x >= 0 and cell.y >= 0 \
			and cell.x < platform.width and cell.y < platform.height


## Platform rectangle in global coordinates.
func get_global_rect() -> Rect2:
	if platform == null:
		return Rect2(global_position, Vector2.ZERO)
	return Rect2(global_position, Vector2(platform.width, platform.height) * CELL_SIZE)


func get_center_global() -> Vector2:
	return get_global_rect().get_center()


# ---------------------------------------------------------------- highlight

func set_highlight(cells: Array, color: Color) -> void:
	_hl_cells.clear()
	for c in cells:
		_hl_cells.append(c)
	_hl_color = color
	queue_redraw()


func clear_highlight() -> void:
	if _hl_cells.is_empty():
		return
	_hl_cells.clear()
	queue_redraw()


# ---------------------------------------------------------------- wire seam mask

func _dir_bit(d: Vector2i) -> int:
	if d == Vector2i.UP:
		return 1
	if d == Vector2i.RIGHT:
		return 2
	if d == Vector2i.DOWN:
		return 4
	if d == Vector2i.LEFT:
		return 8
	return 0


## Connection mask including active wires touching this cell across docked seams (V0.5).
func _get_wire_mask_with_seams(cell: Vector2i) -> int:
	var wires = platform.wire_layer
	var mask: int = wires.get_connection_mask(cell)
	if not wires.is_enabled(cell) or not platform.has_method("get_dock_links"):
		return mask
	for link in platform.get_dock_links():
		var remote = link.get("remote_platform", null)
		if remote == null:
			continue
		var bit := _dir_bit(link.get("local_dir", Vector2i.ZERO))
		if bit == 0:
			continue
		for pair in link.get("seam_pairs", []):
			if pair["local_cell"] == cell and remote.wire_layer.is_enabled(pair["remote_cell"]):
				mask |= bit
				break
	return mask


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if platform == null:
		return
	var w: int = platform.width
	var h: int = platform.height
	draw_rect(Rect2(-6, -6, w * CELL_SIZE + 12, h * CELL_SIZE + 12), COLOR_FRAME)
	for y in h:
		for x in w:
			var col := COLOR_CELL_A if (x + y) % 2 == 0 else COLOR_CELL_B
			draw_rect(Rect2(x * CELL_SIZE, y * CELL_SIZE, CELL_SIZE, CELL_SIZE), col)

	# lower layer: wires
	if wire_view:
		draw_rect(Rect2(0, 0, w * CELL_SIZE, h * CELL_SIZE), COLOR_WIRE_UNDERLAY)
	var wires = platform.wire_layer
	for cell in wires.get_wire_cells():
		var tex := PlaceholderTextures.get_wire_texture(_get_wire_mask_with_seams(cell), wires.is_enabled(cell))
		draw_texture_rect(tex, Rect2(cell_to_local(cell), Vector2(CELL_SIZE, CELL_SIZE)), false)

	# main layer: modules
	var alpha := 0.3 if wire_view else 1.0
	for e in platform.main_grid.get_entries():
		var rect := Rect2(cell_to_local(e.origin), Vector2(e.shape.width, e.shape.height) * CELL_SIZE)
		draw_texture_rect(PlaceholderTextures.get_entry_texture(e), rect, false, Color(1, 1, 1, alpha))
		if not wire_view:
			PlaceholderTextures.draw_label(self, e, rect)
			if e.has_tag("conveyor"):
				var belt_items: Array = e.state.get("items", [])
				if belt_items.size() == 1:
					var it = belt_items[0]
					var ir := Rect2(rect.position + Vector2(8, 8), Vector2(16, 16))
					draw_texture_rect(PlaceholderTextures.get_entry_texture(it), ir, false)
				elif belt_items.size() >= 2:
					for idx in mini(belt_items.size(), 2):
						var it = belt_items[idx]
						var offset := Vector2(3, 9) if idx == 0 else Vector2(15, 9)
						var ir := Rect2(rect.position + offset, Vector2(14, 14))
						draw_texture_rect(PlaceholderTextures.get_entry_texture(it), ir, false)
			elif e.has_inventory():
				draw_rect(Rect2(rect.end.x - 12, rect.position.y + 4, 8, 8), Color(1, 1, 1, 0.85))
				draw_rect(Rect2(rect.end.x - 11, rect.position.y + 5, 6, 6), Color(0.1, 0.1, 0.15, 0.9))

	# drag highlight (green / red / orange) under the cursor
	for c in _hl_cells:
		var r := Rect2(cell_to_local(c), Vector2(CELL_SIZE, CELL_SIZE))
		draw_rect(r, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.45))
		draw_rect(r, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.95), false, 2.0)
