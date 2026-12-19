extends Camera2D
## Camera for the space view. Two modes:
##   free: WASD moves the camera within `radius` of `anchor` (platform center),
##         Q/E rotates the camera;
##   follow: while piloting, the camera sits on `follow_target` and rotates with
##           it (`follow_angle_offset` makes the ship's nose point to screen top).
## Position is snapped to whole pixels, so the pixel-art stays crisp.

const SPEED := 480.0
const ROTATE_SPEED := 2.0
const ZOOM_MIN_BASE := 0.5
const ZOOM_MIN_HARD := 0.1
const ZOOM_MAX := 3.0
const ZOOM_STEP := 0.25

var zoom_min: float = ZOOM_MIN_BASE


## Max distance of the camera center from the anchor (free mode only).
var radius: float = 420.0
## World point the camera returns to in free mode (updated to the shuttle center).
var anchor: Vector2 = Vector2.ZERO
## Target rotation the camera returns to on center_smooth() in free mode.
var anchor_rotation: float = 0.0
## While true WASD moves the free camera (ignored in follow mode).
var input_enabled: bool = true
## While false Q/E rotation is blocked (e.g. while dragging an item in world_input).
var turn_input_enabled: bool = true
## In follow mode WASD/QE moves/rotates the camera offset only when this is true (autopilot
## flies the ship). Manual piloting keeps the camera locked to the ship.
var follow_input_enabled: bool = false
## Body the camera follows while piloting; null in free mode.
var follow_target: Node2D = null
## Added to the target rotation (radians) so the nose points to screen top.
var follow_angle_offset: float = 0.0
## Additional user camera rotation offset in follow mode (Q/E during autopilot).
var follow_rotation_offset: float = 0.0
## Camera offset from the followed body, in the body's frame (WASD moves it).
var follow_offset: Vector2 = Vector2.ZERO
## Max distance of the follow offset from the ship (px).
const FOLLOW_OFFSET_MAX := 600.0

var _pos: Vector2 = Vector2.ZERO
var _recenter: bool = false


func set_zoom_min(p_zoom_min: float) -> void:
	zoom_min = clampf(p_zoom_min, ZOOM_MIN_HARD, ZOOM_MIN_BASE)
	if zoom.x < zoom_min:
		zoom = Vector2(zoom_min, zoom_min)
		_apply()


func _ready() -> void:
	ignore_rotation = false
	position_smoothing_enabled = false
	make_current()


## Mouse wheel zoom (only reaches here when no UI window / HUD control ate
## the event). The world point under the cursor stays fixed; the clamp to the
## platform radius in _apply() keeps the free camera near the platform.
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	var step := 0.0
	if event.button_index == MOUSE_BUTTON_WHEEL_UP:
		step = ZOOM_STEP
	elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		step = -ZOOM_STEP
	if step == 0.0:
		return
	var old_z: float = zoom.x
	var new_z: float = clampf(snappedf(old_z + step, ZOOM_STEP), zoom_min, ZOOM_MAX)
	if is_equal_approx(new_z, old_z):
		return
	var vp := get_viewport()
	var offset: Vector2 = vp.get_mouse_position() - vp.get_visible_rect().size * 0.5
	_pos += offset / old_z - offset / new_z
	zoom = Vector2(new_z, new_z)
	_apply()
	get_viewport().set_input_as_handled()


## Sets the anchor (platform center) and immediately centers on it.
func set_anchor(p_anchor: Vector2, p_radius: float = -1.0) -> void:
	anchor = p_anchor
	if p_radius > 0.0:
		radius = p_radius
	center_now()


## Switches free camera to a platform center/angle, stops following any previous
## target, clamps into the new radius, and smoothly centers + rotates onto it.
func focus_anchor(p_anchor: Vector2, p_angle: float = 0.0, p_radius: float = -1.0) -> void:
	follow_target = null
	anchor = p_anchor
	anchor_rotation = p_angle
	if p_radius > 0.0:
		radius = p_radius
	_recenter = true
	_apply()


## Starts following a body (piloting). The free-mode clamp is skipped.
## Rotation is applied to the camera itself: ignore_rotation must be false,
## otherwise Camera2D ignores the angle it is given.
func set_follow(target: Node2D, angle_offset: float = 0.0) -> void:
	follow_target = target
	follow_angle_offset = angle_offset
	follow_rotation_offset = 0.0
	follow_offset = Vector2.ZERO
	ignore_rotation = false
	_recenter = false


## Leaves follow mode but KEEPS the current rotation, so the shuttle's nose stays
## at the screen top after piloting ends. Free mode WASD still moves the camera.
func clear_follow() -> void:
	follow_target = null
	center_now()


func center_now() -> void:
	_recenter = false
	_pos = anchor
	_apply()


## HUD button: glide back to the platform.
func center_smooth() -> void:
	_recenter = true


func is_centered() -> bool:
	return _pos.distance_to(anchor) < 1.0


func _process(delta: float) -> void:
	if follow_target != null:
		if follow_input_enabled:
			var fturn := _read_turn_dir() if turn_input_enabled else 0.0
			if not is_zero_approx(fturn):
				_recenter = false
				follow_rotation_offset += fturn * ROTATE_SPEED * delta
			elif _recenter:
				follow_rotation_offset = lerp_angle(follow_rotation_offset, 0.0, clampf(delta * 8.0, 0.0, 1.0))
				if absf(follow_rotation_offset) < 0.005:
					follow_rotation_offset = 0.0

			var fdir := _read_move_dir()
			if fdir != Vector2.ZERO:
				_recenter = false
				var move := fdir.normalized().rotated(follow_rotation_offset) * SPEED * delta / zoom.x
				follow_offset = (follow_offset + move).limit_length(FOLLOW_OFFSET_MAX)
			elif _recenter:
				follow_offset = follow_offset.lerp(Vector2.ZERO, clampf(delta * 8.0, 0.0, 1.0))
				if follow_offset.length() < 0.5:
					follow_offset = Vector2.ZERO
					if is_zero_approx(follow_rotation_offset):
						_recenter = false
		elif _recenter:
			follow_offset = Vector2.ZERO
			follow_rotation_offset = 0.0
			_recenter = false

		var base_rot := follow_target.global_rotation + follow_angle_offset
		rotation = base_rot + follow_rotation_offset
		_pos = follow_target.global_position + follow_offset.rotated(base_rot)
		global_position = _pos.round()
		return

	var turn := _read_turn_dir() if (input_enabled and turn_input_enabled) else 0.0
	if not is_zero_approx(turn):
		_recenter = false
		rotation += turn * ROTATE_SPEED * delta

	var dir := _read_move_dir() if input_enabled else Vector2.ZERO
	if dir != Vector2.ZERO:
		_recenter = false
		# Input is in screen axes (W = screen up, D = screen right). The camera may be
		# rotated after piloting, so rotate the move into world space.
		dir = dir.normalized().rotated(rotation)
		_pos += dir * SPEED * delta / zoom.x
	elif _recenter:
		var t := clampf(delta * 8.0, 0.0, 1.0)
		_pos = _pos.lerp(anchor, t)
		rotation = lerp_angle(rotation, anchor_rotation, t)
		var pos_done := _pos.distance_to(anchor) < 0.5
		var rot_done := absf(wrapf(rotation - anchor_rotation, -PI, PI)) < 0.005
		if pos_done and rot_done:
			_pos = anchor
			rotation = anchor_rotation
			_recenter = false
	_apply()


## Raw WASD direction in screen axes (W = up, D = right), zero when idle.
func _read_move_dir() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S):
		dir.y += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		dir.x += 1.0
	return dir


## Raw Q/E turn direction (-1 = Q counter-clockwise, +1 = E clockwise), zero when idle.
func _read_turn_dir() -> float:
	var turn := 0.0
	if Input.is_physical_key_pressed(KEY_E):
		turn += 1.0
	if Input.is_physical_key_pressed(KEY_Q):
		turn -= 1.0
	return turn


func _apply() -> void:
	if follow_target == null:
		var off := _pos - anchor
		if off.length() > radius:
			_pos = anchor + off.limit_length(radius)
	global_position = _pos.round()
