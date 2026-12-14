extends PanelContainer
## Pilot module menu (V0.3). A view only: it emits signals and shows status.
## main.gd owns the state (piloting, autopilot, recorded points).
##
## Modes are exclusive: "Manual control" (pilot the ship with WASD) and
## "Autopilot" (fly between points 1 and 2). Points are recorded from the ship's
## current position and nose angle (world coordinates).

signal manual_requested
signal autopilot_requested(on: bool)
signal record_requested(index: int)
signal close_requested

var _title_label: Label = null
var _mode_label: Label = null
var _status_label: Label = null
var _points_label: Label = null
var _manual_btn: Button = null
var _auto_btn: Button = null
var _rec1_btn: Button = null
var _rec2_btn: Button = null


func _ready() -> void:
	custom_minimum_size = Vector2(260, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	_title_label = Label.new()
	_title_label.text = "Pilot module"
	box.add_child(_title_label)

	_mode_label = Label.new()
	box.add_child(_mode_label)

	_manual_btn = _button(box, "Take manual control")
	_manual_btn.pressed.connect(func(): manual_requested.emit())

	_auto_btn = _button(box, "Autopilot: start")
	_auto_btn.pressed.connect(func(): autopilot_requested.emit(not _auto_on))

	_rec1_btn = _button(box, "Record point 1")
	_rec1_btn.pressed.connect(func(): record_requested.emit(0))
	_rec2_btn = _button(box, "Record point 2")
	_rec2_btn.pressed.connect(func(): record_requested.emit(1))

	_points_label = Label.new()
	box.add_child(_points_label)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status_label)

	var close := _button(box, "Close")
	close.pressed.connect(func(): close_requested.emit())

	set_status({})


var _auto_on: bool = false

func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b


## Refreshes the view from a snapshot built by main.gd:
## {name, piloting, autopilot_on, phase, target (1|2|0), points: [bool, bool], can_fly, reason}.
func set_status(s: Dictionary) -> void:
	if _title_label != null:
		var ship_name := String(s.get("name", ""))
		_title_label.text = "Pilot module" if ship_name == "" else ("Pilot module — %s" % ship_name)
	var piloting: bool = s.get("piloting", false)
	_auto_on = s.get("autopilot_on", false)
	var can_fly: bool = s.get("can_fly", false)
	var points: Array = s.get("points", [false, false])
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
		_auto_btn.disabled = not can_fly or not (_auto_on or (points.size() == 2 and points[0] and points[1]))
		_auto_btn.text = "Autopilot: stop" if _auto_on else "Autopilot: start"
	if _rec1_btn != null:
		_rec1_btn.disabled = _auto_on
		_rec2_btn.disabled = _auto_on
	if _points_label != null:
		_points_label.text = "Point 1: %s   Point 2: %s" % [
			"saved" if points[0] else "-", "saved" if points[1] else "-"]
	if _status_label != null:
		_status_label.text = String(s.get("reason", ""))
