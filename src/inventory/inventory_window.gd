extends Control
## UI window that shows every named inventory of one InventoryModel.
## READ-ONLY view: it draws the model state and redraws on model.changed.
## It never changes inventory data. Picking and dropping entries is done by
## world_input.gd, which uses hit_test() / set_highlight() of this window.
## The window itself only handles moving by its title bar and the close button.

signal close_requested(window)

const PlaceholderTextures = preload("res://src/grid/placeholder_textures.gd")

const CELL := 32
const TITLE_H := 26
const PAD := 8
const LABEL_H := 16
const MIN_W := 150
const TOP_LIMIT := 34

const C_BG := Color(0.10, 0.12, 0.17, 0.97)
const C_TITLE := Color(0.22, 0.28, 0.40)
const C_BORDER := Color(0.45, 0.52, 0.68)
const C_CELL_A := Color(0.14, 0.17, 0.23)
const C_CELL_B := Color(0.17, 0.21, 0.28)

## GridEntry that owns the shown inventory (container / module).
var owner_entry = null
## InventoryModel being shown.
var model = null

## inventory name -> Rect2 (grid area in window-local pixels)
var _grid_rects: Dictionary = {}
var _hl_inv: String = ""
var _hl_cells: Array[Vector2i] = []
var _hl_color: Color = Color.TRANSPARENT
var _moving: bool = false
var _close_btn: Button = null


func setup(entry) -> void:
	owner_entry = entry
	model = entry.inventory
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP
	_layout()
	model.changed.connect(_on_model_changed)
	_close_btn = Button.new()
	_close_btn.text = "X"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.size = Vector2(22, 20)
	_close_btn.position = Vector2(size.x - 26, 3)
	_close_btn.pressed.connect(_on_close_pressed)
	add_child(_close_btn)
	queue_redraw()


func _on_close_pressed() -> void:
	close_requested.emit(self)


func _on_model_changed(_inv_name: String) -> void:
	queue_redraw()


func _layout() -> void:
	_grid_rects.clear()
	var y: int = TITLE_H + PAD
	var w: int = MIN_W
	for n in model.get_names():
		var g = model.get_grid(n)
		var r := Rect2(PAD, y + LABEL_H, g.width * CELL, g.height * CELL)
		_grid_rects[n] = r
		w = maxi(w, int(r.size.x) + PAD * 2)
		y = int(r.end.y) + PAD
	size = Vector2(w, y)
	custom_minimum_size = size


## Returns {} when global_pos is outside the window, {"zone":"frame"} over the
## frame / title, or {"zone":"grid", "inv": name, "cell": Vector2i} over a grid.
func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	for n in _grid_rects.keys():
		var r: Rect2 = _grid_rects[n]
		if r.has_point(p):
			var c := Vector2i(floori((p.x - r.position.x) / CELL), floori((p.y - r.position.y) / CELL))
			return {"zone": "grid", "inv": n, "cell": c}
	return {"zone": "frame"}


func set_highlight(inv_name: String, cells: Array, color: Color) -> void:
	_hl_inv = inv_name
	_hl_cells.clear()
	for c in cells:
		_hl_cells.append(c)
	_hl_color = color
	queue_redraw()


func clear_highlight() -> void:
	if _hl_inv == "" and _hl_cells.is_empty():
		return
	_hl_inv = ""
	_hl_cells.clear()
	queue_redraw()


## Title-bar dragging only. Clicks on the grids are handled by world_input.gd.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if get_parent() != null:
					get_parent().move_child(self, -1)
				_moving = mb.position.y < TITLE_H
			else:
				_moving = false
	elif event is InputEventMouseMotion and _moving:
		var mm := event as InputEventMouseMotion
		var vr: Vector2 = get_viewport_rect().size
		position = Vector2(
				clampf(position.x + mm.relative.x, 40.0 - size.x, vr.x - 40.0),
				clampf(position.y + mm.relative.y, float(TOP_LIMIT), vr.y - TITLE_H))


func _draw() -> void:
	if model == null:
		return
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), C_BG)
	draw_rect(Rect2(0, 0, size.x, TITLE_H), C_TITLE)
	draw_rect(Rect2(Vector2.ZERO, size), C_BORDER, false, 2.0)
	draw_string(font, Vector2(PAD, 18), String(owner_entry.display_name), HORIZONTAL_ALIGNMENT_LEFT, size.x - 40.0, 14, Color.WHITE)
	for n in _grid_rects.keys():
		var r: Rect2 = _grid_rects[n]
		var g = model.get_grid(n)
		draw_string(font, Vector2(r.position.x, r.position.y - 4.0), "%s  %dx%d" % [n, g.width, g.height],
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x, 11, Color(0.75, 0.8, 0.9))
		for cy in g.height:
			for cx in g.width:
				var col: Color = C_CELL_A if (cx + cy) % 2 == 0 else C_CELL_B
				draw_rect(Rect2(r.position + Vector2(cx, cy) * CELL, Vector2(CELL, CELL)), col)
		for e in g.get_entries():
			var er := Rect2(r.position + Vector2(e.origin) * CELL, Vector2(e.shape.width, e.shape.height) * CELL)
			draw_texture_rect(PlaceholderTextures.get_entry_texture(e), er, false)
			if e.layer != "wire":
				PlaceholderTextures.draw_label(self, e, er, 10)
			if e.has_inventory():
				draw_rect(Rect2(er.end.x - 12, er.position.y + 4, 8, 8), Color(1, 1, 1, 0.85))
				draw_rect(Rect2(er.end.x - 11, er.position.y + 5, 6, 6), Color(0.1, 0.1, 0.15, 0.9))
		if n == _hl_inv:
			for c in _hl_cells:
				if not g.in_bounds(c):
					continue
				var hr := Rect2(r.position + Vector2(c) * CELL, Vector2(CELL, CELL))
				draw_rect(hr, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.45))
				draw_rect(hr, Color(_hl_color.r, _hl_color.g, _hl_color.b, 0.95), false, 2.0)
