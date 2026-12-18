extends PanelContainer
## Recipe selection popup for fabricator machines (V0.6).
## Shown on first double-click after placement until a recipe is chosen.

signal recipe_selected(machine, recipe_id: String)
signal close_requested()

var _machine = null
var _title: Label = null
var _list_box: VBoxContainer = null


func _ready() -> void:
	custom_minimum_size = Vector2(260, 130)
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
	_title.text = "Select Recipe"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)

	var close_btn := Button.new()
	close_btn.text = "X"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(func(): close_requested.emit())
	header.add_child(close_btn)

	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	root.add_child(_list_box)


func setup(machine, recipes: Array) -> void:
	_machine = machine
	if _title != null:
		_title.text = "%s — Select Recipe" % String(machine.display_name)
	for child in _list_box.get_children():
		child.queue_free()
	var station := String(machine.def.get("production", {}).get("station", ""))
	var count := 0
	for r in recipes:
		if String(r.get("station", "")) != station:
			continue
		var rid := String(r.get("id", ""))
		var label_text := "%s (%ss, %s E)" % [
			String(r.get("display_name", rid)),
			str(r.get("duration", 10)),
			str(r.get("power_consumption", 5))
		]
		var btn := Button.new()
		btn.text = label_text
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(func(): recipe_selected.emit(_machine, rid))
		_list_box.add_child(btn)
		count += 1
	if count == 0:
		var empty := Label.new()
		empty.text = "No recipes available."
		_list_box.add_child(empty)

func hit_test(global_pos: Vector2) -> Dictionary:
	var p: Vector2 = global_pos - global_position
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	return {"zone": "frame"}
