class_name SafeSpinBox
extends SpinBox

## SpinBox subclass that disables mousewheel value editing and forwards wheel scrolling
## to the nearest ancestor ScrollContainer so you can scroll freely while hovering or editing fields.

const WHEEL_SCROLL_STEP_PX: float = 44.0


func _ready() -> void:
	var le: LineEdit = get_line_edit()
	if le != null and not le.gui_input.is_connected(_on_line_edit_gui_input):
		le.gui_input.connect(_on_line_edit_gui_input)


func _gui_input(event: InputEvent) -> void:
	if _is_wheel_event(event):
		_forward_wheel_to_scroll_container(event as InputEventMouseButton)
		accept_event()


func _on_line_edit_gui_input(event: InputEvent) -> void:
	if _is_wheel_event(event):
		_forward_wheel_to_scroll_container(event as InputEventMouseButton)
		get_line_edit().accept_event()


static func _is_wheel_event(event: InputEvent) -> bool:
	if not (event is InputEventMouseButton):
		return false
	var mb: InputEventMouseButton = event
	return (
		mb.button_index == MOUSE_BUTTON_WHEEL_UP
		or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN
		or mb.button_index == MOUSE_BUTTON_WHEEL_LEFT
		or mb.button_index == MOUSE_BUTTON_WHEEL_RIGHT
	)


func _forward_wheel_to_scroll_container(mb: InputEventMouseButton) -> void:
	if not mb.pressed:
		return
	var node: Node = get_parent()
	while node != null:
		if node is ScrollContainer:
			var sc: ScrollContainer = node
			var step_mult: float = mb.factor if mb.factor > 0.0 else 1.0
			var delta_px: int = int(round(WHEEL_SCROLL_STEP_PX * step_mult))
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				sc.scroll_vertical = maxi(0, sc.scroll_vertical - delta_px)
			elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				var max_v: int = 0
				var vbar: VScrollBar = sc.get_v_scroll_bar()
				if vbar != null:
					max_v = maxi(0, int(vbar.max_value - vbar.page))
				sc.scroll_vertical = mini(max_v, sc.scroll_vertical + delta_px)
			return
		node = node.get_parent()
