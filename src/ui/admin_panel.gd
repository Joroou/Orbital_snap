extends PanelContainer
## Sandbox Admin / Debug Spawner panel.
## Opened via the HUD "Admin" button. Allows picking:
##   - any item or module from DataRegistry to stamp onto a platform grid
##   - any platform preset from data/ships/presets.json to spawn at cursor
##   - a depletable asteroid (ore type, radius, max ore) to spawn at cursor

signal item_spawn_selected(def_id: String)
signal preset_spawn_selected(preset_id: String, force_static: bool)
signal single_platform_spawn_requested()
signal asteroid_spawn_selected(ore_id: String, radius: float, max_ore: int)
signal spawn_cancelled()
signal delete_mode_requested()
signal close_requested()

const TITLE_H := 26
const LIST_H := 210

var _registry = null
var _tabs: TabContainer = null
var _moving: bool = false

# Items & Modules tab
var _search: LineEdit = null
var _filter_mode: String = "all" # "all" | "module" | "item"
var _filter_buttons: Dictionary = {}
var _items_scroll: ScrollContainer = null
var _items_box: VBoxContainer = null

# Platforms tab
var _static_override: CheckBox = null
var _presets_scroll: ScrollContainer = null
var _presets_box: VBoxContainer = null

# Asteroids tab
var _ore_select: OptionButton = null
var _radius_spin: SpinBox = null
var _ore_amount_spin: SpinBox = null

# Active spawn status bar
var _mode_label: Label = null
var _delete_btn: Button = null
var _cancel_btn: Button = null


func _ready() -> void:
	custom_minimum_size = Vector2(310, 380)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.09, 0.11, 0.16, 0.97)
	bg.border_color = Color(0.45, 0.55, 0.72)
	bg.set_border_width_all(2)
	bg.content_margin_left = 10
	bg.content_margin_right = 10
	bg.content_margin_top = 8
	bg.content_margin_bottom = 8
	add_theme_stylebox_override("panel", bg)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	# Header
	var header := HBoxContainer.new()
	root.add_child(header)

	var title := Label.new()
	title.text = "Admin Spawner"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "X"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(func(): close_requested.emit())
	header.add_child(close_btn)

	# Tabs
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.focus_mode = Control.FOCUS_NONE
	root.add_child(_tabs)

	_build_items_tab()
	_build_presets_tab()
	_build_asteroids_tab()

	# Footer status + cancel
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 6)
	root.add_child(footer)

	_mode_label = Label.new()
	_mode_label.text = "Mode: idle"
	_mode_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mode_label.add_theme_font_size_override("font_size", 11)
	_mode_label.add_theme_color_override("font_color", Color(0.75, 0.82, 0.92))
	_mode_label.clip_text = true
	footer.add_child(_mode_label)

	_delete_btn = Button.new()
	_delete_btn.text = "Delete"
	_delete_btn.toggle_mode = true
	_delete_btn.focus_mode = Control.FOCUS_NONE
	_delete_btn.add_theme_color_override("font_color", Color(1.0, 0.48, 0.48))
	_delete_btn.pressed.connect(func(): delete_mode_requested.emit())
	footer.add_child(_delete_btn)

	_cancel_btn = Button.new()
	_cancel_btn.text = "Cancel"
	_cancel_btn.focus_mode = Control.FOCUS_NONE
	_cancel_btn.visible = false
	_cancel_btn.pressed.connect(func(): spawn_cancelled.emit())
	footer.add_child(_cancel_btn)


func _build_items_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "Items"
	tab.add_theme_constant_override("separation", 5)
	_tabs.add_child(tab)

	_search = LineEdit.new()
	_search.placeholder_text = "Search item or module..."
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String): _rebuild_items_list())
	tab.add_child(_search)

	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 4)
	tab.add_child(filters)

	for pair in [["all", "All"], ["module", "Modules"], ["item", "Items"]]:
		var key: String = pair[0]
		var label: String = pair[1]
		var btn := Button.new()
		btn.text = label
		btn.toggle_mode = true
		btn.button_pressed = (key == _filter_mode)
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(func(): _set_filter_mode(key))
		filters.add_child(btn)
		_filter_buttons[key] = btn

	_items_scroll = ScrollContainer.new()
	_items_scroll.custom_minimum_size = Vector2(280, LIST_H)
	_items_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_items_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_items_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_items_scroll.gui_input.connect(_on_scroll_gui_input.bind(_items_scroll))
	tab.add_child(_items_scroll)

	_items_box = VBoxContainer.new()
	_items_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_items_box.add_theme_constant_override("separation", 2)
	_items_scroll.add_child(_items_box)

	var hint := Label.new()
	hint.text = "LMB on grid/container: place | Q/E rotate | F flip | RMB/Esc cancel"
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tab.add_child(hint)


func _build_presets_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "Platforms"
	tab.add_theme_constant_override("separation", 6)
	_tabs.add_child(tab)

	_static_override = CheckBox.new()
	_static_override.text = "Force spawn as static (station)"
	_static_override.focus_mode = Control.FOCUS_NONE
	tab.add_child(_static_override)

	_presets_scroll = ScrollContainer.new()
	_presets_scroll.custom_minimum_size = Vector2(280, LIST_H)
	_presets_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_presets_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_presets_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_presets_scroll.gui_input.connect(_on_scroll_gui_input.bind(_presets_scroll))
	tab.add_child(_presets_scroll)

	_presets_box = VBoxContainer.new()
	_presets_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_presets_box.add_theme_constant_override("separation", 4)
	_presets_scroll.add_child(_presets_box)

	var hint := Label.new()
	hint.text = "Pick a preset, then click anywhere in space to spawn."
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tab.add_child(hint)


func _build_asteroids_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "Asteroids"
	tab.add_theme_constant_override("separation", 8)
	_tabs.add_child(tab)

	var ore_row := HBoxContainer.new()
	tab.add_child(ore_row)
	var ore_lbl := Label.new()
	ore_lbl.text = "Ore type:"
	ore_lbl.custom_minimum_size = Vector2(96, 0)
	ore_row.add_child(ore_lbl)
	_ore_select = OptionButton.new()
	_ore_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ore_select.focus_mode = Control.FOCUS_NONE
	ore_row.add_child(_ore_select)

	var rad_row := HBoxContainer.new()
	tab.add_child(rad_row)
	var rad_lbl := Label.new()
	rad_lbl.text = "Radius (px):"
	rad_lbl.custom_minimum_size = Vector2(96, 0)
	rad_row.add_child(rad_lbl)
	_radius_spin = SpinBox.new()
	_radius_spin.min_value = 40.0
	_radius_spin.max_value = 1200.0
	_radius_spin.step = 20.0
	_radius_spin.value = 380.0
	_radius_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rad_row.add_child(_radius_spin)

	var amt_row := HBoxContainer.new()
	tab.add_child(amt_row)
	var amt_lbl := Label.new()
	amt_lbl.text = "Max ore:"
	amt_lbl.custom_minimum_size = Vector2(96, 0)
	amt_row.add_child(amt_lbl)
	_ore_amount_spin = SpinBox.new()
	_ore_amount_spin.min_value = 1.0
	_ore_amount_spin.max_value = 10000.0
	_ore_amount_spin.step = 10.0
	_ore_amount_spin.value = 80.0
	_ore_amount_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amt_row.add_child(_ore_amount_spin)

	var spawn_btn := Button.new()
	spawn_btn.text = "Spawn Asteroid at Cursor"
	spawn_btn.focus_mode = Control.FOCUS_NONE
	spawn_btn.pressed.connect(_on_asteroid_spawn_pressed)
	tab.add_child(spawn_btn)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab.add_child(spacer)

	var hint := Label.new()
	hint.text = "Click anywhere in space to place the asteroid. RMB/Esc cancels."
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tab.add_child(hint)


func setup(registry) -> void:
	_registry = registry
	_rebuild_items_list()
	_rebuild_presets_list()
	_rebuild_ore_options()


func set_spawn_status(text: String, active: bool, is_delete: bool = false) -> void:
	if _mode_label != null:
		_mode_label.text = text
		var col := Color(0.75, 0.82, 0.92)
		if active:
			col = Color(1.0, 0.45, 0.45) if is_delete else Color(0.45, 0.95, 0.65)
		_mode_label.add_theme_color_override("font_color", col)
	if _cancel_btn != null:
		_cancel_btn.visible = active
	if _delete_btn != null:
		_delete_btn.set_pressed_no_signal(is_delete)


func _set_filter_mode(mode: String) -> void:
	_filter_mode = mode
	for key in _filter_buttons:
		var btn: Button = _filter_buttons[key]
		btn.set_pressed_no_signal(key == _filter_mode)
	_rebuild_items_list()


func _rebuild_items_list() -> void:
	if _items_box == null or _registry == null:
		return
	for child in _items_box.get_children():
		child.queue_free()

	var query := _search.text.strip_edges().to_lower() if _search != null else ""
	var ids: Array = []
	if _filter_mode == "all" or _filter_mode == "module":
		for mid in _registry.get_module_ids():
			ids.append({"id": String(mid), "kind": "module"})
	if _filter_mode == "all" or _filter_mode == "item":
		for iid in _registry.get_item_ids():
			ids.append({"id": String(iid), "kind": "item"})

	ids.sort_custom(func(a, b):
		var da: Dictionary = _registry.get_def(a["id"])
		var db: Dictionary = _registry.get_def(b["id"])
		return String(da.get("display_name", a["id"])) < String(db.get("display_name", b["id"]))
	)

	var shown := 0
	for rec in ids:
		var sid: String = rec["id"]
		var kind: String = rec["kind"]
		var def: Dictionary = _registry.get_def(sid)
		var display := String(def.get("display_name", sid))
		if query != "" and not display.to_lower().contains(query) and not sid.to_lower().contains(query):
			continue

		var shape_rows: Array = def.get("shape", ["X"])
		var h: int = shape_rows.size()
		var w: int = String(shape_rows[0]).length() if h > 0 else 1
		var layer := String(def.get("layer", "main"))
		var tag_suffix := " [wire]" if layer == "wire" else ""
		var kind_tag := "M" if kind == "module" else "I"

		var row_btn := Button.new()
		row_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row_btn.focus_mode = Control.FOCUS_NONE
		row_btn.mouse_filter = Control.MOUSE_FILTER_PASS
		row_btn.text = "[%s] %s (%dx%d)%s" % [kind_tag, display, w, h, tag_suffix]
		row_btn.tooltip_text = "%s\nID: %s" % [String(def.get("description", "")), sid]
		var col := Color.from_string(String(def.get("color", "#ffffff")), Color.WHITE)
		row_btn.add_theme_color_override("font_color", col.lightened(0.28))
		row_btn.pressed.connect(func(): item_spawn_selected.emit(sid))
		_items_box.add_child(row_btn)
		shown += 1

	if shown == 0:
		var empty := Label.new()
		empty.text = "Nothing found"
		empty.add_theme_color_override("font_color", Color(0.65, 0.70, 0.80))
		_items_box.add_child(empty)


func _rebuild_presets_list() -> void:
	if _presets_box == null or _registry == null:
		return
	for child in _presets_box.get_children():
		child.queue_free()

	var single_btn := Button.new()
	single_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	single_btn.focus_mode = Control.FOCUS_NONE
	single_btn.mouse_filter = Control.MOUSE_FILTER_PASS
	single_btn.text = "+ New 1x1 Platform (single plate)"
	single_btn.pressed.connect(func():
		single_platform_spawn_requested.emit()
	)
	_presets_box.add_child(single_btn)

	var preset_ids: Array = _registry.get_preset_ids()
	preset_ids.sort()
	for pid in preset_ids:
		var spid := String(pid)
		var preset: Dictionary = _registry.get_preset(spid)
		var w := 5
		var h := 7
		if preset.has("layout"):
			var rows: Array = Array(preset["layout"])
			h = rows.size()
			w = 0
			for r in rows:
				w = maxi(w, String(r).length())
		else:
			var psize: Dictionary = preset.get("platform", {})
			w = int(psize.get("width", 5))
			h = int(psize.get("height", 7))
		var is_static := bool(preset.get("is_static", false))
		var kind_str := "static" if is_static else "dynamic"

		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_filter = Control.MOUSE_FILTER_PASS
		btn.text = "%s (%dx%d, %s)" % [spid, w, h, kind_str]
		btn.pressed.connect(func():
			var force_static := _static_override != null and _static_override.button_pressed
			preset_spawn_selected.emit(spid, force_static)
		)
		_presets_box.add_child(btn)


func _rebuild_ore_options() -> void:
	if _ore_select == null or _registry == null:
		return
	_ore_select.clear()
	var item_ids: Array = _registry.get_item_ids()
	item_ids.sort()
	var default_idx := 0
	var idx := 0
	for id in item_ids:
		var sid := String(id)
		var def: Dictionary = _registry.get_def(sid)
		var tags: Array = Array(def.get("tags", []))
		if not tags.has("ore"):
			continue
		var display := String(def.get("display_name", sid))
		_ore_select.add_item("%s (%s)" % [display, sid], idx)
		_ore_select.set_item_metadata(idx, sid)
		if sid == "iron_ore":
			default_idx = idx
		idx += 1
	if _ore_select.item_count > 0:
		_ore_select.select(default_idx)


func _on_asteroid_spawn_pressed() -> void:
	if _ore_select == null or _ore_select.item_count == 0:
		return
	var ore_id := String(_ore_select.get_item_metadata(_ore_select.selected))
	var rad := float(_radius_spin.value) if _radius_spin != null else 380.0
	var amt := int(_ore_amount_spin.value) if _ore_amount_spin != null else 80
	asteroid_spawn_selected.emit(ore_id, rad, amt)


func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	return {"zone": "frame"}


func _on_scroll_gui_input(event: InputEvent, scroll: ScrollContainer = null) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed and scroll != null:
				var step := -36 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 36
				scroll.scroll_vertical = maxi(0, scroll.scroll_vertical + step)
			get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed and _tabs != null:
				var active_scroll: ScrollContainer = null
				if _tabs.current_tab == 0:
					active_scroll = _items_scroll
				elif _tabs.current_tab == 1:
					active_scroll = _presets_scroll
				if active_scroll != null:
					var step := -36 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 36
					active_scroll.scroll_vertical = maxi(0, active_scroll.scroll_vertical + step)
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
