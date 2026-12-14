extends RefCounted
## Minimal base class for the headless unit tests.
## Every method named test_* in a subclass is run by test_runner.gd.

const TetrisShape = preload("res://src/grid/tetris_shape.gd")
const GridEntry = preload("res://src/grid/grid_entry.gd")

var failures: Array[String] = []
var checks: int = 0
## Name of the test method currently running (set by the runner).
var current_test: String = ""


func check(cond: bool, msg: String = "") -> void:
	checks += 1
	if not cond:
		failures.append("%s: %s" % [current_test, msg])


func check_eq(actual, expected, msg: String = "") -> void:
	checks += 1
	if typeof(actual) != typeof(expected) or actual != expected:
		failures.append("%s: %s (expected %s, got %s)" % [current_test, msg, str(expected), str(actual)])


## Optional hook called before each test method.
func before_each() -> void:
	pass


## Creates a standalone entry with a shape built from text rows.
func make_entry(rows: Array, tags: Array = [], kind: String = "module", def_id: String = "test"):
	var e = GridEntry.new(def_id, TetrisShape.from_rows(rows))
	e.tags = tags.duplicate()
	e.kind = kind
	return e
