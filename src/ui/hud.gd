extends CanvasLayer
## Minimal HUD, built in code: platform list (shuttles / stations) to center
## and switch camera target, wire-view toggle, controls hint and a status line.

signal platform_selected(id: String)
signal wire_view_toggled(enabled: bool)
signal admin_toggle_requested()

var _platforms_box: HBoxContainer = null
var _platform_buttons: Dictionary = {}
var _selected_id: String = ""
var _status: Label = null
var _status_timer: float = 0.0
var _admin_btn: Button = null


func _ready() -> void:
	layer = 10
	var bar := PanelContainer.new()
	bar.position = Vector2(8, 8)
	add_child(bar)
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	bar.add_child(box)

	var label := Label.new()
	label.text = "Platforms:"
	box.add_child(label)

	_platforms_box = HBoxContainer.new()
	_platforms_box.add_theme_constant_override("separation", 4)
	box.add_child(_platforms_box)

	var wire_btn := CheckButton.new()
	wire_btn.text = "Wire view"
	wire_btn.focus_mode = Control.FOCUS_NONE
	wire_btn.toggled.connect(func(on: bool): wire_view_toggled.emit(on))
	box.add_child(wire_btn)

	_admin_btn = Button.new()
	_admin_btn.text = "Admin"
	_admin_btn.toggle_mode = true
	_admin_btn.focus_mode = Control.FOCUS_NONE
	_admin_btn.pressed.connect(func(): admin_toggle_requested.emit())
	box.add_child(_admin_btn)

	var hint := Label.new()
	hint.text = "WASD camera | drag LMB: move | double click: open container / toggle wire | Q/E rotate, F flip while dragging"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.8, 0.85, 0.95))
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	hint.position = Vector2(8, 0)
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_top = -48.0
	hint.offset_left = 8.0
	add_child(hint)

	_status = Label.new()
	_status.anchor_top = 1.0
	_status.anchor_bottom = 1.0
	_status.offset_top = -26.0
	_status.offset_left = 8.0
	_status.add_theme_font_size_override("font_size", 13)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_status)


## Populates the platform list from [{id: String, name: String}, ...].
func set_platforms(items: Array, selected_id: String = "") -> void:
	if _platforms_box == null:
		return
	for child in _platforms_box.get_children():
		child.queue_free()
	_platform_buttons.clear()
	_selected_id = selected_id
	for item in items:
		var pid := String(item.get("id", ""))
		var pname := String(item.get("name", pid))
		var btn := Button.new()
		btn.text = pname
		btn.toggle_mode = true
		btn.button_pressed = (pid == _selected_id)
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(func():
			set_selected_platform(pid)
			platform_selected.emit(pid)
		)
		_platforms_box.add_child(btn)
		_platform_buttons[pid] = btn


func set_admin_open(on: bool) -> void:
	if _admin_btn != null:
		_admin_btn.set_pressed_no_signal(on)


func set_selected_platform(id: String) -> void:
	_selected_id = id
	for pid in _platform_buttons:
		var btn: Button = _platform_buttons[pid]
		btn.set_pressed_no_signal(pid == _selected_id)


func show_status(text: String, color: Color = Color(1, 1, 1)) -> void:
	if _status == null:
		return
	_status.text = text
	_status.add_theme_color_override("font_color", color)
	_status_timer = 4.0


func _process(delta: float) -> void:
	if _status != null and _status_timer > 0.0:
		_status_timer -= delta
		if _status_timer <= 0.0:
			_status.text = ""
