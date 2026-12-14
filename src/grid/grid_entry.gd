extends RefCounted
## Pure data record for one placed object (module or item).
## Shared by the world grid, the wire layer and inventories.
## It holds NO node/sprite references; renderers look at it read-only.

const TetrisShape = preload("res://src/grid/tetris_shape.gd")

static var _next_uid: int = 1

var uid: int = 0
var def_id: String = ""
## "module" or "item"
var kind: String = "module"
var display_name: String = ""
## Short text shown in the hover tooltip (from JSON "description").
var description: String = ""
var color: Color = Color.WHITE
var tags: Array = []
## "main" (modules, conveyors) or "wire" (lower layer)
var layer: String = "main"
## Current orientation (TetrisShape). Q/E/F mutate it while dragging.
var shape = null
## Top-left cell inside the grid that currently holds this entry.
var origin: Vector2i = Vector2i.ZERO
## Optional InventoryModel (untyped on purpose: avoids a preload cycle).
var inventory = null
## Shape rows as created (orientation 0). Used to generate textures.
var base_rows: Array = []
## Quarter turns clockwise relative to the (flipped) base shape, 0..3.
var rot: int = 0
var flipped: bool = false
## Definition dictionary this entry was created from (JSON data; treat as read-only).
var def: Dictionary = {}
## Mutable runtime state used by simulation systems (battery energy, mining progress...).
var state: Dictionary = {}


func _init(p_def_id: String = "", p_shape = null) -> void:
	uid = _next_uid
	_next_uid += 1
	def_id = p_def_id
	shape = p_shape
	if p_shape != null:
		base_rows = p_shape.to_rows()


func has_tag(tag: String) -> bool:
	return tags.has(tag)


func is_container() -> bool:
	return tags.has("container")


func has_inventory() -> bool:
	return inventory != null


## Absolute grid cells covered when the entry's top-left corner is at pos.
func get_cells_at(pos: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if shape == null:
		return out
	for c in shape.get_cells():
		out.append(pos + c)
	return out


## Orientation model: current = R^rot( F^flipped( base ) ), where R is a
## clockwise quarter turn and F a horizontal mirror. The renderer uses
## (rot, flipped) to orient the placeholder texture like the shape.
func rotate_ccw() -> void:
	shape.rotate_ccw()
	rot = (rot + 3) % 4


func rotate_cw() -> void:
	shape.rotate_cw()
	rot = (rot + 1) % 4


func flip() -> void:
	shape.flip()
	flipped = not flipped
	# F * R^k = R^-k * F
	rot = (4 - rot) % 4


## Snapshot used to restore the exact orientation (e.g. after a rejected drop).
func save_orientation() -> Dictionary:
	return {"rot": rot, "flipped": flipped, "rows": shape.to_rows()}


func restore_orientation(state: Dictionary) -> void:
	rot = int(state["rot"])
	flipped = bool(state["flipped"])
	shape = TetrisShape.from_rows(state["rows"])
