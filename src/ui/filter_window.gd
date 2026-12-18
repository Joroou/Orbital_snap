extends PanelContainer
## Filter selection popup for conveyor_filter modules (V0.6).
## Double-click a filter belt to toggle which item ids are allowed through.

signal filter_changed(filter_entry, allowed_ids: Array)
signal close_requested()

const TITLE_H := 26
const LIST_H := 180

var _entry = null
var _registry = null
var _title: Label = null
var _search: LineEdit = null
var _scroll: ScrollContainer = null
var _list_box: VBoxContainer = null
var _moving: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(260, 270)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.10, 0.12, 0.17, 0.97)
	bg.border_color = Color(0.45, 0.52, 0.68)
	bg.set_border_width_all(2)
	bg.content_margin_left = 10
	bg.content_margin_right = 10
	bg.content_margin_top = 8
	bg.content_margin_bottom = 8
	add_theme_stylebox_override("panel", bg)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)

	_title = Label.new()
	_title.text = "Conveyor Filter"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)

	var close_btn := Button.new()
	close_btn.text = "X"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(func(): close_requested.emit())
	header.add_child(close_btn)

	_search = LineEdit.new()
	_search.placeholder_text = "Search item..."
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String): _rebuild_list())
	root.add_child(_search)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(236, LIST_H)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.gui_input.connect(_on_scroll_gui_input)
	root.add_child(_scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 2)
	_scroll.add_child(_list_box)


func setup(entry, registry) -> void:
	_entry = entry
	_registry = registry
	if _title != null:
		_title.text = "%s — Filter" % String(entry.display_name)
	if _search != null:
		_search.text = ""
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_rebuild_list()


func _rebuild_list() -> void:
	if _list_box == null or _entry == null or _registry == null:
		return
	for child in _list_box.get_children():
		child.queue_free()

	var query := _search.text.strip_edges().to_lower() if _search != null else ""
	var current: Array = Array(_entry.state.get("filter_ids", [])).duplicate()
	var item_ids: Array = _registry.get_item_ids()
	item_ids.sort()
	var shown := 0
	for id in item_ids:
		var sid := String(id)
		var def: Dictionary = _registry.get_def(sid)
		var display := String(def.get("display_name", sid))
		if query != "" and not display.to_lower().contains(query) and not sid.to_lower().contains(query):
			continue
		var cb := CheckBox.new()
		cb.text = display
		cb.focus_mode = Control.FOCUS_NONE
		cb.button_pressed = current.has(sid)
		cb.toggled.connect(func(on: bool): _on_item_toggled(sid, on))
		_list_box.add_child(cb)
		shown += 1

	if shown == 0:
		var empty := Label.new()
		empty.text = "Nothing found"
		empty.add_theme_color_override("font_color", Color(0.65, 0.70, 0.80))
		_list_box.add_child(empty)


func _on_item_toggled(item_id: String, on: bool) -> void:
	if _entry == null:
		return
	var allowed: Array = Array(_entry.state.get("filter_ids", [])).duplicate()
	if on:
		if not allowed.has(item_id):
			allowed.append(item_id)
	else:
		allowed.erase(item_id)
	_entry.state["filter_ids"] = allowed
	filter_changed.emit(_entry, allowed)


func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	return {"zone": "frame"}


func _on_scroll_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			# Let ScrollContainer consume scrolling and prevent CameraRig from zooming.
			get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			get_viewport().set_input_as_handled()
			return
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
				clampf(position.y + mm.relative.y, 34.0, vr.y - TITLE_H))
