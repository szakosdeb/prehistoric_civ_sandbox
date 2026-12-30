class_name MapCamera
extends Camera2D

## Smooth pan (Middle/Right drag or WASD) and cursor-centered scroll-wheel zoom.

const MIN_ZOOM: float = 0.28
const MAX_ZOOM: float = 3.20
const ZOOM_STEP: float = 1.14
const KEY_PAN_SPEED: float = 620.0

var _dragging: bool = false


func _ready() -> void:
	position_smoothing_enabled = false


func _process(delta: float) -> void:
	# Do not pan with WASD if user is typing in a LineEdit / SpinBox.
	var focused: Control = get_viewport().gui_get_focus_owner()
	if focused is LineEdit:
		return

	var move_dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A):
		move_dir.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		move_dir.x += 1.0
	if Input.is_key_pressed(KEY_W):
		move_dir.y -= 1.0
	if Input.is_key_pressed(KEY_S):
		move_dir.y += 1.0

	if move_dir != Vector2.ZERO:
		position += move_dir.normalized() * (KEY_PAN_SPEED * delta / zoom.x)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at_cursor(ZOOM_STEP)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at_cursor(1.0 / ZOOM_STEP)
	elif event is InputEventMouseMotion and _dragging:
		var mm: InputEventMouseMotion = event
		position -= mm.relative / zoom.x


func _zoom_at_cursor(factor: float) -> void:
	var old_zoom: float = zoom.x
	var new_zoom: float = clampf(old_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	if is_equal_approx(old_zoom, new_zoom):
		return
	var mouse_world_before: Vector2 = get_global_mouse_position()
	zoom = Vector2(new_zoom, new_zoom)
	var mouse_world_after: Vector2 = get_global_mouse_position()
	position += (mouse_world_before - mouse_world_after)


func frame_world_bounds(bounds: Rect2, viewport_size: Vector2, left_pad: float = 280.0, right_pad: float = 340.0) -> void:
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		position = Vector2.ZERO
		zoom = Vector2.ONE
		return

	var usable_w: float = maxf(240.0, viewport_size.x - left_pad - right_pad - 48.0)
	var usable_h: float = maxf(200.0, viewport_size.y - 96.0)
	var zx: float = usable_w / bounds.size.x
	var zy: float = usable_h / bounds.size.y
	var target_z: float = clampf(minf(zx, zy), MIN_ZOOM, 1.65)
	zoom = Vector2(target_z, target_z)

	# Offset camera slightly so the map sits centered in the open viewport area between side panels.
	var panel_shift_px: float = (right_pad - left_pad) * 0.5
	position = bounds.get_center() + Vector2(panel_shift_px / target_z, 0.0)
