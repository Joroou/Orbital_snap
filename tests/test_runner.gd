extends Node
## Headless-friendly test runner. Runs every test_* method of every script in
## TEST_SCRIPTS, prints a report and (when no window is shown) quits with exit
## code 0 on success / 1 on failure.
##
## In the editor: open tests/test_runner.tscn and press "Run Current Scene" (F6).
## Headless:      godot --headless --path . res://tests/test_runner.tscn

const TEST_SCRIPTS: Array[String] = [
	"res://tests/test_tetris_shape.gd",
	"res://tests/test_grid_model.gd",
	"res://tests/test_inventory_model.gd",
	"res://tests/test_item_interaction.gd",
	"res://tests/test_v02_rules.gd",
	"res://tests/test_simulation.gd",
	"res://tests/test_v03_data.gd",
	"res://tests/test_v03_flight.gd",
	"res://tests/test_v03_autopilot.gd",
	"res://tests/test_v05_docking.gd",
	"res://tests/test_hull_shapes.gd",


]

var total_checks: int = 0
var total_tests: int = 0
var all_failures: Array[String] = []


func _ready() -> void:
	run_all()
	var ok := all_failures.is_empty()
	var summary := "%s: %d tests, %d checks, %d failures" % [
			"PASSED" if ok else "FAILED", total_tests, total_checks, all_failures.size()]
	print("==== ", summary, " ====")
	_show_label(summary, ok)
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if ok else 1)


func run_all() -> void:
	for path in TEST_SCRIPTS:
		var script = load(path)
		if script == null:
			all_failures.append("Cannot load %s" % path)
			print("[ERROR] cannot load ", path)
			continue
		print("-- ", path.get_file())
		var methods: Array[String] = []
		for m in script.get_script_method_list():
			if String(m["name"]).begins_with("test_"):
				methods.append(m["name"])
		methods.sort()
		for method_name in methods:
			# Fresh instance per test: no shared state between tests.
			var t = script.new()
			t.current_test = method_name
			t.before_each()
			t.call(method_name)
			total_tests += 1
			total_checks += t.checks
			if t.failures.is_empty():
				print("   ok    ", method_name)
			else:
				print("   FAIL  ", method_name)
				for f in t.failures:
					print("         - ", f)
					all_failures.append("%s::%s" % [path.get_file(), f])


func _show_label(text: String, ok: bool) -> void:
	var layer := CanvasLayer.new()
	var label := Label.new()
	label.text = text
	label.position = Vector2(16, 16)
	label.add_theme_color_override("font_color", Color.LIME_GREEN if ok else Color.TOMATO)
	layer.add_child(label)
	add_child(layer)
