extends Control
## Docking port menu (V0.5), styled to match InventoryWindow:
## dark panel background, title bar with close "X" button, border frame,
## draggable by the title bar, and hit_test() so world clicks do not pass through.
## A view only: it emits signals and displays snapshots built by main.gd.

signal auto_dock_toggled(on: bool)
signal dock_requested
signal undock_requested
signal close_requested

const TITLE_H := 26
const PAD := 8
const TOP_LIMIT := 34
const WIN_W := 260
const WIN_H := 168

const C_BG := Color(0.10, 0.12, 0.17, 0.97)
const C_TITLE := Color(0.22, 0.28, 0.40)
const C_BORDER := Color(0.45, 0.52, 0.68)

var _title_text: String = "Docking Port"
var _status_label: Label = null
var _target_label: Label = null
var _auto_btn: Button = null
var _action_btn: Button = null
var _close_btn: Button = null
var _content: VBoxContainer = null

var _auto_on: bool = true
var _is_docked: bool = false
var _moving: bool = false
var _last_key: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	size = Vector2(WIN_W, WIN_H)
	custom_minimum_size = Vector2(WIN_W, WIN_H)

	_close_btn = Button.new()
	_close_btn.text = "X"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.size = Vector2(22, 20)
	_close_btn.position = Vector2(WIN_W - 26, 3)
	_close_btn.pressed.connect(func(): close_requested.emit())
	add_child(_close_btn)

	_content = VBoxContainer.new()
	_content.position = Vector2(PAD, TITLE_H + PAD)
	_content.size = Vector2(WIN_W - PAD * 2, WIN_H - TITLE_H - PAD * 2)
	_content.add_theme_constant_override("separation", 6)
	add_child(_content)

	_status_label = Label.new()
	_status_label.custom_minimum_size = Vector2(WIN_W - PAD * 2, 18)
	_status_label.clip_text = true
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.98))
	_content.add_child(_status_label)

	_target_label = Label.new()
	_target_label.custom_minimum_size = Vector2(WIN_W - PAD * 2, 28)
	_target_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_target_label.add_theme_font_size_override("font_size", 11)
	_target_label.add_theme_color_override("font_color", Color(0.75, 0.80, 0.90))
	_content.add_child(_target_label)

	_auto_btn = _button(_content, "Auto-dock: ON")
	_auto_btn.pressed.connect(func(): auto_dock_toggled.emit(not _auto_on))

	_action_btn = _button(_content, "Dock now")
	_action_btn.pressed.connect(func():
		if _is_docked:
			undock_requested.emit()
		else:
			dock_requested.emit()
	)

	set_status({})
	queue_redraw()


func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b


## Keeps compatibility with world_input.gd so clicks inside the menu do not hit the world.
func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	return {"zone": "frame"}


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
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), C_BG)
	draw_rect(Rect2(0, 0, size.x, TITLE_H), C_TITLE)
	draw_rect(Rect2(Vector2.ZERO, size), C_BORDER, false, 2.0)
	if font != null:
		draw_string(font, Vector2(PAD, 18), _title_text, HORIZONTAL_ALIGNMENT_LEFT, size.x - 40.0, 14, Color.WHITE)


## Refreshes the view from a snapshot built by main.gd:
## {name, status, auto_dock, is_docked, can_dock, cooldown, partner_name, distance_cells, reason}.
func set_status(s: Dictionary) -> void:
	var ship_name := String(s.get("name", ""))
	var title := "Docking Port" if ship_name == "" else ("Docking Port — %s" % ship_name)
	var auto_on := bool(s.get("auto_dock", true))
	var is_docked := bool(s.get("is_docked", false))
	var st := String(s.get("status", "idle"))
	var cd := maxf(float(s.get("cooldown", 0.0)), 0.0)
	var can_dock := bool(s.get("can_dock", false))
	var partner := String(s.get("partner_name", ""))
	var dist_cells := float(s.get("distance_cells", -1.0))
	var reason := String(s.get("reason", ""))

	var key := "%s|%s|%s|%s|%.1f|%s|%s|%.1f|%s" % [title, auto_on, is_docked, st, cd, can_dock, partner, dist_cells, reason]
	if key == _last_key:
		return
	_last_key = key

	_title_text = title
	_auto_on = auto_on
	_is_docked = is_docked

	if _status_label != null:
		match st:
			"docked":
				_status_label.text = "Status: Docked%s" % ("" if partner == "" else (" with %s" % partner))
			"approaching":
				_status_label.text = "Status: Aligning..."
			"cooldown":
				_status_label.text = "Status: Cooldown (%.1fs)" % cd
			"not_on_edge":
				_status_label.text = "Status: Face must point to space"
			"blocked":
				_status_label.text = "Status: Path blocked"
			_:
				_status_label.text = "Status: Ready"

	if _target_label != null:
		if _is_docked:
			_target_label.text = "Seam wires & adjacent modules linked."
		elif reason != "":
			_target_label.text = reason
		elif dist_cells >= 0.0 and partner != "":
			_target_label.text = "Nearest port: %s (%.1f cells)" % [partner, dist_cells]
		else:
			_target_label.text = "No matching port nearby."

	if _auto_btn != null:
		_auto_btn.text = "Auto-dock: ON" if _auto_on else "Auto-dock: OFF"

	if _action_btn != null:
		if _is_docked:
			_action_btn.text = "Undock"
			_action_btn.disabled = false
		elif st == "approaching":
			_action_btn.text = "Aligning..."
			_action_btn.disabled = true
		else:
			_action_btn.text = "Dock now"
			_action_btn.disabled = not can_dock or cd > 0.0

	queue_redraw()
