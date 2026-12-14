extends "res://tests/test_case.gd"
## TetrisShape: construction, Q (ccw), E (cw), F (flip).


func test_from_rows_and_size() -> void:
	var s = TetrisShape.from_rows(["XXX", ".X."])
	check_eq(s.width, 3, "width")
	check_eq(s.height, 2, "height")
	check_eq(s.cell_count(), 4, "cell count")
	check(s.is_filled(1, 1), "stem filled")
	check(not s.is_filled(0, 1), "hole empty")
	check(not s.is_filled(9, 9), "out of range is empty")


func test_rect() -> void:
	var s = TetrisShape.rect(3, 3)
	check_eq(s.cell_count(), 9, "3x3 has 9 cells")
	check_eq(s.get_size(), Vector2i(3, 3), "size")


func test_rotate_cw_t_shape() -> void:
	var s = TetrisShape.from_rows(["XXX", ".X."])
	s.rotate_cw()
	check_eq(s.get_size(), Vector2i(2, 3), "size swapped")
	check_eq(s.to_rows(), [".X", "XX", ".X"], "stem points left after E")


func test_rotate_ccw_t_shape() -> void:
	var s = TetrisShape.from_rows(["XXX", ".X."])
	s.rotate_ccw()
	check_eq(s.get_size(), Vector2i(2, 3), "size swapped")
	check_eq(s.to_rows(), ["X.", "XX", "X."], "stem points right after Q")


func test_cw_then_ccw_is_identity() -> void:
	var s = TetrisShape.from_rows(["XX.", ".XX", "..X"])
	var before: Array = s.to_rows()
	s.rotate_cw().rotate_ccw()
	check_eq(s.to_rows(), before, "E then Q restores the shape")


func test_four_rotations_is_identity() -> void:
	var s = TetrisShape.from_rows(["XXX", ".X."])
	var before: Array = s.to_rows()
	for i in 4:
		s.rotate_cw()
	check_eq(s.to_rows(), before, "4x E restores the shape")
	for i in 4:
		s.rotate_ccw()
	check_eq(s.to_rows(), before, "4x Q restores the shape")


func test_flip() -> void:
	var s = TetrisShape.from_rows(["X.", "X.", "XX"])
	s.flip()
	check_eq(s.to_rows(), [".X", ".X", "XX"], "mirrored horizontally")
	s.flip()
	check_eq(s.to_rows(), ["X.", "X.", "XX"], "double flip is identity")


func test_flip_keeps_size() -> void:
	var s = TetrisShape.from_rows(["XXX", ".X."])
	s.flip()
	check_eq(s.get_size(), Vector2i(3, 2), "size unchanged")
	check_eq(s.to_rows(), ["XXX", ".X."], "symmetric T is unchanged")


func test_duplicate_is_independent() -> void:
	var a = TetrisShape.from_rows(["X.", "XX"])
	var b = a.duplicate()
	b.rotate_cw()
	check_eq(a.to_rows(), ["X.", "XX"], "original untouched")
	check(not a.equals(b), "rotated copy differs")
	check(a.equals(a.duplicate()), "fresh copy equals original")


func test_get_cells_row_major() -> void:
	var s = TetrisShape.from_rows(["X.", "XX"])
	var cells: Array = Array(s.get_cells())
	check_eq(cells, [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1)], "cells")
