extends Control
## Pilot module window (V0.3). Styled like InventoryWindow with draggable
## title bar and close button, containing status lines and control buttons
## instead of an inventory grid. View only: emits signals and shows status.

signal manual_requested
signal autopilot_requested(on: bool)
signal record_requested(index: int)
signal close_requested

const TITLE_H := 26
const PAD := 8
const MIN_W := 240
const TOP_LIMIT := 34
const BODY_FONT_SIZE := 11
const ROW_SEP := 4

const C_BG := Color(0.10, 0.12, 0.17, 0.97)
const C_TITLE := Color(0.22, 0.28, 0.40)
const C_BORDER := Color(0.45, 0.52, 0.68)
const C_BTN_NORMAL := Color(0.14, 0.17, 0.23, 0.95)
const C_BTN_HOVER := Color(0.20, 0.25, 0.34, 0.98)
const C_BTN_PRESSED := Color(0.25, 0.32, 0.44, 1.0)
const C_BTN_DISABLED := Color(0.12, 0.14, 0.18, 0.65)

var _box: VBoxContainer = null
var _mode_label: Label = null
var _status_label: Label = null
var _points_label: Label = null
var _manual_btn: Button = null
var _auto_btn: Button = null
var _rec1_btn: Button = null
var _rec2_btn: Button = null
var _close_btn: Button = null

var _title_text: String = "Pilot module"
var _auto_on: bool = false
var _moving: bool = false


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(MIN_W, TITLE_H + PAD * 2)

	_box = VBoxContainer.new()
	_box.position = Vector2(PAD, TITLE_H + PAD)
	_box.add_theme_constant_override("separation", ROW_SEP)
	add_child(_box)

	_mode_label = _label("")
	_points_label = _label("")

	var rec_row := HBoxContainer.new()
	rec_row.add_theme_constant_override("separation", ROW_SEP)
	_box.add_child(rec_row)

	_rec1_btn = _button(rec_row, "Rec 1")
	_rec1_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rec1_btn.pressed.connect(func(): record_requested.emit(0))

	_rec2_btn = _button(rec_row, "Rec 2")
	_rec2_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rec2_btn.pressed.connect(func(): record_requested.emit(1))

	_manual_btn = _button(_box, "Take manual control")
	_manual_btn.pressed.connect(func(): manual_requested.emit())

	_auto_btn = _button(_box, "Autopilot: start")
	_auto_btn.pressed.connect(func(): autopilot_requested.emit(not _auto_on))

	_status_label = _label("")

	var close_btn := _button(_box, "Close")
	close_btn.pressed.connect(func(): close_requested.emit())

	_close_btn = Button.new()
	_close_btn.text = "X"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.size = Vector2(22, 20)
	_close_btn.position = Vector2(MIN_W - 26, 3)
	_close_btn.pressed.connect(func(): close_requested.emit())
	add_child(_close_btn)

	if get_viewport() != null:
		get_viewport().size_changed.connect(_clamp_to_viewport)

	set_status({})


func _label(initial_text: String) -> Label:
	var lbl := Label.new()
	lbl.text = initial_text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.custom_minimum_size = Vector2(float(MIN_W - PAD * 2), 0.0)
	lbl.add_theme_font_size_override("font_size", BODY_FONT_SIZE)
	lbl.add_theme_color_override("font_color", Color(0.82, 0.86, 0.94))
	_box.add_child(lbl)
	return lbl


func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 22)
	b.add_theme_font_size_override("font_size", BODY_FONT_SIZE)
	_apply_button_style(b, 3)
	parent.add_child(b)
	return b


func _apply_button_style(b: Button, margin_v: int) -> void:
	b.add_theme_stylebox_override("normal", _make_box(C_BTN_NORMAL, C_BORDER, margin_v))
	b.add_theme_stylebox_override("hover", _make_box(C_BTN_HOVER, C_BORDER, margin_v))
	b.add_theme_stylebox_override("pressed", _make_box(C_BTN_PRESSED, Color.WHITE, margin_v))
	b.add_theme_stylebox_override("disabled", _make_box(C_BTN_DISABLED, C_BORDER.darkened(0.35), margin_v))
	b.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(0.55, 0.60, 0.70))


func _make_box(bg_color: Color, border_color: Color, margin_v: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_color
	sb.border_color = border_color
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb


## Used by world_input.gd so clicks, drags and hover tooltips over this window
## are blocked from passing through to inventory windows or the world underneath.
func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	return {"zone": "frame"}


func _measure_label_height(lbl: Label, width: float) -> float:
	if lbl == null or not lbl.visible:
		return 0.0
	if lbl.text.is_empty():
		return 0.0
	var font := lbl.get_theme_font("font")
	if font == null:
		font = ThemeDB.fallback_font
	var font_size := lbl.get_theme_font_size("font_size")
	if font_size <= 0:
		font_size = BODY_FONT_SIZE
	if font == null:
		return float(font_size + 4)
	var measured := font.get_multiline_string_size(
			lbl.text,
			HORIZONTAL_ALIGNMENT_LEFT,
			maxf(1.0, width),
			font_size)
	return ceilf(measured.y) + 2.0


func _recalc_size() -> void:
	if _box == null:
		return

	var inner_w: float = float(MIN_W - PAD * 2)

	var labels: Array[Label] = [_mode_label, _points_label, _status_label]
	for lbl in labels:
		if lbl == null:
			continue
		var h := _measure_label_height(lbl, inner_w)
		lbl.custom_minimum_size = Vector2(inner_w, h)
		lbl.size = Vector2(inner_w, h)

	_box.custom_minimum_size = Vector2(inner_w, 0.0)
	_box.size = Vector2(inner_w, 0.0)

	var content_h: float = 0.0
	var visible_count: int = 0
	for child in _box.get_children():
		if not (child is Control):
			continue
		var ctrl := child as Control
		if not ctrl.visible:
			continue
		var ch := ctrl.get_combined_minimum_size().y
		if ctrl is Label:
			ch = _measure_label_height(ctrl as Label, inner_w)
		content_h += ch
		visible_count += 1
	if visible_count > 1:
		content_h += float(ROW_SEP * (visible_count - 1))

	var total_w: float = float(MIN_W)
	var total_h: float = float(TITLE_H + PAD * 2) + content_h

	custom_minimum_size = Vector2(MIN_W, TITLE_H + PAD * 2)
	_box.size = Vector2(inner_w, content_h)

	var new_size := Vector2(total_w, total_h)
	var changed := size != new_size
	size = new_size

	if _close_btn != null:
		_close_btn.position = Vector2(size.x - 26.0, 3.0)

	_clamp_to_viewport()
	if changed:
		queue_redraw()


func _clamp_to_viewport() -> void:
	if not is_inside_tree():
		return
	var vr: Vector2 = get_viewport_rect().size
	if vr.x <= 0.0 or vr.y <= 0.0:
		return
	var max_x: float = maxf(float(PAD), vr.x - size.x - float(PAD))
	var max_y: float = maxf(float(TOP_LIMIT), vr.y - size.y - float(PAD))
	position = Vector2(
			clampf(position.x, float(PAD), max_x),
			clampf(position.y, float(TOP_LIMIT), max_y))


## Title-bar dragging and z-order raise, matching InventoryWindow.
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
		position += mm.relative
		_clamp_to_viewport()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), C_BG)
	draw_rect(Rect2(0, 0, size.x, TITLE_H), C_TITLE)
	draw_rect(Rect2(Vector2.ZERO, size), C_BORDER, false, 2.0)
	if font != null:
		draw_string(
				font,
				Vector2(PAD, 18),
				_title_text,
				HORIZONTAL_ALIGNMENT_LEFT,
				size.x - 40.0,
				14,
				Color.WHITE)


## Refreshes the view from a snapshot built by main.gd:
## {name, piloting, autopilot_on, phase, target (1|2|0), points: [bool, bool], can_fly, reason}.
func set_status(s: Dictionary) -> void:
	var ship_name := String(s.get("name", ""))
	var new_title := "Pilot module" if ship_name == "" else ("Pilot module — %s" % ship_name)
	var title_changed := _title_text != new_title
	_title_text = new_title

	var piloting: bool = s.get("piloting", false)
	_auto_on = s.get("autopilot_on", false)
	var can_fly: bool = s.get("can_fly", false)
	var points: Array = s.get("points", [false, false])
	var p0 := points.size() > 0 and bool(points[0])
	var p1 := points.size() > 1 and bool(points[1])

	if _mode_label != null:
		if _auto_on:
			_mode_label.text = "Mode: autopilot (phase %s, target %s)" % [s.get("phase", "-"), s.get("target", "-")]
		elif piloting:
			_mode_label.text = "Mode: manual control"
		else:
			_mode_label.text = "Mode: off"

	if _manual_btn != null:
		_manual_btn.disabled = _auto_on or not can_fly
		_manual_btn.text = "Manual control: on" if (piloting and not _auto_on) else "Take manual control"

	if _auto_btn != null:
		_auto_btn.disabled = not can_fly or not (_auto_on or (p0 and p1))
		_auto_btn.text = "Autopilot: stop" if _auto_on else "Autopilot: start"

	if _rec1_btn != null:
		_rec1_btn.disabled = _auto_on
	if _rec2_btn != null:
		_rec2_btn.disabled = _auto_on

	if _points_label != null:
		_points_label.text = "Point 1: %s  |  Point 2: %s" % [
			"saved" if p0 else "-",
			"saved" if p1 else "-"]

	if _status_label != null:
		var reason := String(s.get("reason", ""))
		_status_label.text = reason
		_status_label.visible = not reason.is_empty()

	_recalc_size()
	if title_changed:
		queue_redraw()
