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
		var tex := PlaceholderTextures.get_wire_texture(wires.get_connection_mask(cell), wires.is_enabled(cell))
		draw_texture_rect(tex, Rect2(cell_to_local(cell), Vector2(CELL_SIZE, CELL_SIZE)), false)

	# main layer: modules
	var alpha := 0.3 if wire_view else 1.0
	for e in platform.main_grid.get_entries():
		var rect := Rect2(cell_to_local(e.origin), Vector2(e.shape.width, e.shape.height) * CELL_SIZE)
		draw_texture_rect(PlaceholderTextures.get_entry_texture(e), rect, false, Color(1, 1, 1, alpha))
		if not wire_view:
			PlaceholderTextures.draw_label(self, e, rect)
			if e.has_inventory():
				# small "has inventory" marker (double-click opens it)
				draw_rect(Rect2(rect.end.x - 12, rect.position.y + 4, 8, 8), Color(1, 1, 1, 0.85))
				draw_rect(Rect2(rect.end.x - 11, rect.position.y + 5, 6, 6), Color(0.1, 0.1, 0.15, 0.9))

	# drag highlight (green / red / orange) under the cursor
	for c in _hl_cells:
		var r := Rect2(cell_to_local(c), Vector2(CELL_SIZE, CELL_SIZE))
		draw_rect(r, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.45))
		draw_rect(r, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.95), false, 2.0)
