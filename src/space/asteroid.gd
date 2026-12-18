extends StaticBody2D
## Depletable ore asteroid in space (V0.4).
## Has circular collision and finite ore reserve; ore bars are drawn at each
## active laser hit point in main.gd.

signal depleted(asteroid)

@export var radius: float = 56.0
@export var max_ore: int = 10
@export var ore_id: String = "ore"

var ore: int = 10


func _ready() -> void:
	ore = clampi(ore, 0, max_ore)
	var col := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = radius
	col.shape = shape
	add_child(col)

	var mat := PhysicsMaterial.new()
	mat.bounce = 0.2
	mat.friction = 0.2
	physics_material_override = mat
	queue_redraw()


func setup(p_radius: float, p_max_ore: int, p_ore_id: String = "ore") -> void:
	radius = p_radius
	max_ore = maxi(p_max_ore, 1)
	ore = max_ore
	ore_id = p_ore_id
	queue_redraw()


## Extracts up to `amount` units of ore. Deletes the asteroid when depleted.
func extract_ore(amount: int) -> int:
	if ore <= 0 or amount <= 0:
		return 0
	var taken := mini(amount, ore)
	ore -= taken
	queue_redraw()
	if ore <= 0:
		depleted.emit(self)
		queue_free()
	return taken


func _draw() -> void:
	var base := Color(0.36, 0.34, 0.32)
	var rim := Color(0.58, 0.55, 0.50)
	var vein := Color(0.55, 0.42, 0.26)
	if ore_id == "iron_ore":
		base = Color(0.30, 0.34, 0.40)
		rim = Color(0.56, 0.62, 0.70)
		vein = Color(0.72, 0.78, 0.86)
	elif ore_id == "copper_ore":
		base = Color(0.36, 0.30, 0.26)
		rim = Color(0.68, 0.46, 0.32)
		vein = Color(0.84, 0.48, 0.26)
	draw_circle(Vector2.ZERO, radius, base)
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 64, rim, 2.5)
	draw_circle(Vector2(-radius * 0.28, -radius * 0.18), radius * 0.16, vein)
	draw_circle(Vector2(radius * 0.24, radius * 0.22), radius * 0.14, vein)
	draw_circle(Vector2(radius * 0.12, -radius * 0.34), radius * 0.10, vein)
