extends Node2D
## Space backdrop: black with a dark blue grid drawn in world coordinates.
## Because the grid is fixed in the world, motion and rotation of the shuttle
## are visible against it. Drawn only; no logic.

const CELL := 64.0
const HALF_EXTENT := 4000.0
const COLOR_BG := Color(0.0, 0.0, 0.0)
const COLOR_LINE := Color(0.08, 0.14, 0.32)


func _ready() -> void:
	z_index = -100


func _draw() -> void:
	draw_rect(Rect2(-HALF_EXTENT, -HALF_EXTENT, HALF_EXTENT * 2.0, HALF_EXTENT * 2.0), COLOR_BG, true)
	var steps := int(HALF_EXTENT / CELL)
	for i in range(-steps, steps + 1):
		var x := float(i) * CELL
		draw_line(Vector2(x, -HALF_EXTENT), Vector2(x, HALF_EXTENT), COLOR_LINE, 1.0)
		draw_line(Vector2(-HALF_EXTENT, x), Vector2(HALF_EXTENT, x), COLOR_LINE, 1.0)
