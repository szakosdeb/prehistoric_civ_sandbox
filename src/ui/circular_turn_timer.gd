class_name CircularTurnTimer
extends PanelContainer

## Bottom-right circular radial progress bar with speed controls underneath.
## - Pause: nothing happens (toggled by Spacebar or Pause button; stepping back a turn also pauses).
## - Setting Speed 1-4 or MAX NEVER unpauses.
## - Speed 1 = 10.0s, Speed 2 = 5.0s, Speed 3 = 2.0s, Speed 4 = 0.1s.
## - Speed 5 (MAX) = Frame-budgeted turbo batch execution (hides map until paused to eliminate flicker).
## - Next Turn button enabled for immediate single-turn advance.
## - Prev Turn button (Left Arrow) rewinds 1 turn and pauses, so a running timer never replays the undone turn.

signal turn_calculation_started()
signal turn_triggered()
signal turn_back_triggered()
signal batch_turns_requested(budget_usec: int)
signal turn_calculation_finished()
signal max_speed_active_changed(is_active: bool)
signal end_iteration_all_win_requested()
signal abandon_iteration_requested()

const SPEED_MAX: int = 5
const MAX_FRAME_BUDGET_USEC: int = 11500 # ~11.5 ms per frame keeps UI responsive at ~60 FPS
const TURN_KEY_HOLD_INITIAL_DELAY_SEC: float = 0.28 # Prevents accidental double-step on a normal tap
const TURN_KEY_HOLD_INTERVAL_SEC: float = 0.08 # ~12.5 turns/sec cap while holding Left/Right Arrow (smooth, map visible)

const SPEED_DURATIONS: Dictionary = {
	1: 10.0,
	2: 5.0,
	3: 2.0,
	4: 0.1,
}


class _RingCanvas extends Control:
	var ratio: float = 0.0
	var paused: bool = true
	var iter_num: int = 1
	var turn_num: int = 0
	var speed_idx: int = 2
	var turns_per_sec: float = 0.0

	func _draw() -> void:
		var center: Vector2 = size * 0.5
		var radius: float = minf(size.x, size.y) * 0.5 - 8.0
		var ring_width: float = 8.0

		# Track background circle
		draw_arc(center, radius, 0.0, TAU, 64, Color(0.22, 0.20, 0.18, 1.0), ring_width, true)

		var is_max_running: bool = (not paused) and (speed_idx == SPEED_MAX)
		var draw_ratio: float = 1.0 if is_max_running else ratio

		# Progress arc starting at 12 o'clock (-PI / 2); steady full ring in MAX mode to prevent ring flicker
		if draw_ratio > 0.001:
			var arc_col: Color = UiThemeHelper.ACCENT_PAUSED if paused else UiThemeHelper.ACCENT_OCHRE
			var end_angle: float = -PI * 0.5 + clampf(draw_ratio, 0.0, 1.0) * TAU
			draw_arc(center, radius, -PI * 0.5, end_angle, 64, arc_col, ring_width, true)

		var font: Font = ThemeDB.fallback_font
		var speed_name: String = "MAX" if speed_idx == SPEED_MAX else ("SPEED %d" % speed_idx)
		var state_str: String = "PAUSED" if paused else speed_name
		var state_col: Color = UiThemeHelper.ACCENT_PAUSED if paused else UiThemeHelper.ACCENT_OCHRE
		var iter_str: String = "Iter %d" % iter_num
		var sub_str: String = ("%d turns/s" % int(round(turns_per_sec))) if is_max_running else ("Turn %d" % turn_num)

		draw_string(
			font,
			Vector2(0.0, center.y - 12.0),
			state_str,
			HORIZONTAL_ALIGNMENT_CENTER,
			size.x,
			11,
			state_col
		)
		draw_string(
			font,
			Vector2(0.0, center.y + 2.0),
			iter_str,
			HORIZONTAL_ALIGNMENT_CENTER,
			size.x,
			13,
			UiThemeHelper.TEXT_PRIMARY
		)
		draw_string(
			font,
			Vector2(0.0, center.y + 17.0),
			sub_str,
			HORIZONTAL_ALIGNMENT_CENTER,
			size.x,
			11,
			UiThemeHelper.TEXT_MUTED
		)


var is_paused: bool = true
var speed_level: int = 2
var progress_ratio: float = 0.0
var displayed_iteration: int = 1
var displayed_turn: int = 0
var measured_turns_per_sec: float = 0.0

var _is_calculating: bool = false
var _was_max_active: bool = false
var _can_step_back: bool = false
var _held_turn_key: Key = KEY_NONE # KEY_LEFT, KEY_RIGHT, or KEY_NONE (most recent press wins)
var _turn_key_hold_sec: float = 0.0
var _turn_key_repeat_accum: float = 0.0
var _ring_canvas: _RingCanvas = null
var _prev_turn_btn: Button = null
var _pause_btn: Button = null
var _next_turn_btn: Button = null
var _speed_buttons: Dictionary = {} # int -> Button
var _speed_caption: Label = null


func _ready() -> void:
	add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_PANEL, UiThemeHelper.BORDER_STONE, 6, 8))
	_build_ui()
	_refresh_visuals()


func is_calculating() -> bool:
	return _is_calculating


func is_max_speed_running() -> bool:
	return (not is_paused) and (speed_level == SPEED_MAX)


func report_batch_turns_completed(turns_done: int, delta_sec: float) -> void:
	if delta_sec > 0.0001:
		var inst_rate: float = float(turns_done) / delta_sec
		measured_turns_per_sec = inst_rate if measured_turns_per_sec <= 0.1 else lerpf(measured_turns_per_sec, inst_rate, 0.25)


func _build_ui() -> void:
	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 5)
	add_child(root_vbox)

	_ring_canvas = _RingCanvas.new()
	_ring_canvas.custom_minimum_size = Vector2(96.0, 96.0)
	_ring_canvas.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	root_vbox.add_child(_ring_canvas)

	_speed_caption = Label.new()
	_speed_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_speed_caption.add_theme_font_size_override("font_size", 11)
	_speed_caption.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	root_vbox.add_child(_speed_caption)

	# Row 1 under circle: Prev Turn + Pause (Space) + Next Turn
	var top_controls := HBoxContainer.new()
	top_controls.alignment = BoxContainer.ALIGNMENT_CENTER
	top_controls.add_theme_constant_override("separation", 5)
	root_vbox.add_child(top_controls)

	_prev_turn_btn = Button.new()
	_prev_turn_btn.text = "|< Prev Turn"
	_prev_turn_btn.custom_minimum_size = Vector2(80.0, 26.0)
	_prev_turn_btn.add_theme_font_size_override("font_size", 11)
	_prev_turn_btn.tooltip_text = "Step back 1 turn and pause (Left Arrow; hold to rewind)."
	UiThemeHelper.style_button(_prev_turn_btn, false)
	_prev_turn_btn.pressed.connect(trigger_manual_prev_turn)
	top_controls.add_child(_prev_turn_btn)

	_pause_btn = Button.new()
	_pause_btn.custom_minimum_size = Vector2(106.0, 26.0)
	_pause_btn.add_theme_font_size_override("font_size", 11)
	_pause_btn.tooltip_text = "Toggle Pause / Unpause (Spacebar)."
	_pause_btn.pressed.connect(toggle_pause)
	top_controls.add_child(_pause_btn)

	_next_turn_btn = Button.new()
	_next_turn_btn.text = "Next Turn >|"
	_next_turn_btn.custom_minimum_size = Vector2(80.0, 26.0)
	_next_turn_btn.add_theme_font_size_override("font_size", 11)
	_next_turn_btn.tooltip_text = "Advance simulation by 1 turn immediately (Right Arrow; hold to fast-forward)."
	UiThemeHelper.style_button(_next_turn_btn, false)
	_next_turn_btn.pressed.connect(trigger_manual_next_turn)
	top_controls.add_child(_next_turn_btn)

	# Row 2 under circle: Speeds 1, 2, 3, 4, MAX (selecting speed NEVER unpauses!)
	var speed_row := HBoxContainer.new()
	speed_row.alignment = BoxContainer.ALIGNMENT_CENTER
	speed_row.add_theme_constant_override("separation", 4)
	root_vbox.add_child(speed_row)

	var labels: Dictionary = {
		1: "1",
		2: "2",
		3: "3",
		4: "4",
		SPEED_MAX: "MAX",
	}
	var tooltips: Dictionary = {
		1: "Speed 1: 10.0s per turn (does not unpause)",
		2: "Speed 2: 5.0s per turn (does not unpause)",
		3: "Speed 3: 2.0s per turn (does not unpause)",
		4: "Speed 4: 0.1s per turn / 10 turns/sec (does not unpause)",
		SPEED_MAX: "MAX Speed: Runs turns as fast as CPU safely handles; hides map until paused to eliminate flicker (does not unpause)",
	}

	for lvl in [1, 2, 3, 4, SPEED_MAX]:
		var s_btn := Button.new()
		s_btn.text = String(labels[lvl])
		s_btn.custom_minimum_size = Vector2(48.0 if lvl == SPEED_MAX else 40.0, 25.0)
		s_btn.tooltip_text = String(tooltips[lvl])
		var captured_lvl: int = lvl
		s_btn.pressed.connect(func() -> void: set_speed_level(captured_lvl))
		speed_row.add_child(s_btn)
		_speed_buttons[lvl] = s_btn

	# Row 3 under speeds: End Iteration (All Win) + Abandon Iteration
	var iter_ctrl_row := HBoxContainer.new()
	iter_ctrl_row.alignment = BoxContainer.ALIGNMENT_CENTER
	iter_ctrl_row.add_theme_constant_override("separation", 5)
	root_vbox.add_child(iter_ctrl_row)

	var end_all_win_btn := Button.new()
	end_all_win_btn.text = "End Iteration (All Win)"
	end_all_win_btn.add_theme_font_size_override("font_size", 11)
	end_all_win_btn.tooltip_text = "Start next iteration immediately and count every surviving community as a winner."
	UiThemeHelper.style_button(end_all_win_btn, false, Color(0.36, 0.72, 0.44, 1.0))
	end_all_win_btn.pressed.connect(_on_end_iteration_all_win_pressed)
	iter_ctrl_row.add_child(end_all_win_btn)

	var abandon_btn := Button.new()
	abandon_btn.text = "Abandon Iteration"
	abandon_btn.add_theme_font_size_override("font_size", 11)
	abandon_btn.tooltip_text = "Discard current iteration from logs & stats and start the next iteration fresh."
	UiThemeHelper.style_button(abandon_btn, false, UiThemeHelper.ACCENT_PAUSED)
	abandon_btn.pressed.connect(_on_abandon_iteration_pressed)
	iter_ctrl_row.add_child(abandon_btn)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke: InputEventKey = event
		if ke.keycode == KEY_SPACE:
			if ke.pressed and not ke.echo:
				var focused: Control = get_viewport().gui_get_focus_owner()
				if focused is LineEdit:
					return
				toggle_pause()
				get_viewport().set_input_as_handled()
		elif ke.keycode == KEY_RIGHT or ke.keycode == KEY_LEFT:
			var focused_t: Control = get_viewport().gui_get_focus_owner()
			if focused_t is LineEdit:
				_set_held_turn_key(KEY_NONE)
				return
			if ke.pressed:
				if not ke.echo:
					_set_held_turn_key(ke.keycode)
					_trigger_turn_for_key(ke.keycode)
			elif _held_turn_key == ke.keycode:
				_set_held_turn_key(KEY_NONE)
			get_viewport().set_input_as_handled()


func _set_held_turn_key(key: Key) -> void:
	_held_turn_key = key
	_turn_key_hold_sec = 0.0
	_turn_key_repeat_accum = 0.0


func _trigger_turn_for_key(key: Key) -> void:
	if is_max_speed_running():
		return
	if key == KEY_LEFT:
		trigger_manual_prev_turn()
	else:
		trigger_manual_next_turn()


func _process(delta: float) -> void:
	if _is_calculating:
		return

	# Hold-Arrow fast-forward / rewind (capped rate, max 1 turn per frame, map remains visible)
	if _held_turn_key != KEY_NONE:
		var focused_ctrl: Control = get_viewport().gui_get_focus_owner()
		if (not Input.is_key_pressed(_held_turn_key)) or (focused_ctrl is LineEdit):
			_set_held_turn_key(KEY_NONE)
		elif not is_max_speed_running():
			_turn_key_hold_sec += delta
			if _turn_key_hold_sec >= TURN_KEY_HOLD_INITIAL_DELAY_SEC:
				_turn_key_repeat_accum += delta
				if _turn_key_repeat_accum >= TURN_KEY_HOLD_INTERVAL_SEC:
					# Cap to 1 turn per rendered frame to avoid stutter/flickering bursts
					_turn_key_repeat_accum = fmod(_turn_key_repeat_accum, TURN_KEY_HOLD_INTERVAL_SEC)
					_trigger_turn_for_key(_held_turn_key)
					return

	if is_paused:
		return

	if speed_level == SPEED_MAX:
		_is_calculating = true
		turn_calculation_started.emit()
		batch_turns_requested.emit(MAX_FRAME_BUDGET_USEC)
		_is_calculating = false
		_sync_ring()
		return

	var duration: float = float(SPEED_DURATIONS.get(speed_level, 5.0))
	progress_ratio += delta / maxf(duration, 0.01)

	if progress_ratio >= 1.0:
		progress_ratio = 1.0
		_sync_ring()
		_execute_single_turn_now()
	else:
		_sync_ring()


func _execute_single_turn_now() -> void:
	_is_calculating = true
	turn_calculation_started.emit()
	turn_triggered.emit()
	progress_ratio = 0.0
	_is_calculating = false
	turn_calculation_finished.emit()
	_refresh_visuals()


func toggle_pause() -> void:
	UiThemeHelper.commit_active_focus(self)
	is_paused = not is_paused
	if is_paused:
		measured_turns_per_sec = 0.0
		turn_calculation_finished.emit()
	_update_max_active_signal()
	_refresh_visuals()


func set_speed_level(new_level: int) -> void:
	# Explicitly does NOT modify is_paused. Only Space or clicking Pause toggles pause state.
	if new_level != SPEED_MAX and not SPEED_DURATIONS.has(new_level):
		return
	speed_level = new_level
	if speed_level != SPEED_MAX:
		measured_turns_per_sec = 0.0
	if not is_max_speed_running():
		turn_calculation_finished.emit()
	_update_max_active_signal()
	_refresh_visuals()


func _update_max_active_signal() -> void:
	var now_max: bool = is_max_speed_running()
	if now_max != _was_max_active:
		_was_max_active = now_max
		max_speed_active_changed.emit(now_max)


func trigger_manual_next_turn() -> void:
	if _is_calculating:
		return
	UiThemeHelper.commit_active_focus(self)
	_execute_single_turn_now()


func set_can_step_back(can_step_back: bool) -> void:
	_can_step_back = can_step_back
	_refresh_prev_turn_button()


func trigger_manual_prev_turn() -> void:
	if _is_calculating or not _can_step_back or is_max_speed_running():
		return
	UiThemeHelper.commit_active_focus(self)
	# Rewinding always pauses; otherwise a running timer would immediately replay the undone turn.
	is_paused = true
	_is_calculating = true
	turn_calculation_started.emit()
	turn_back_triggered.emit()
	progress_ratio = 0.0
	_is_calculating = false
	turn_calculation_finished.emit()
	_refresh_visuals()


func _refresh_prev_turn_button() -> void:
	if _prev_turn_btn != null:
		_prev_turn_btn.disabled = (not _can_step_back) or is_max_speed_running()


func _on_end_iteration_all_win_pressed() -> void:
	if _is_calculating:
		return
	UiThemeHelper.commit_active_focus(self)
	progress_ratio = 0.0
	end_iteration_all_win_requested.emit()
	_refresh_visuals()


func _on_abandon_iteration_pressed() -> void:
	if _is_calculating:
		return
	UiThemeHelper.commit_active_focus(self)
	progress_ratio = 0.0
	abandon_iteration_requested.emit()
	_refresh_visuals()


func reset_for_new_world(turn_num: int = 0, iter_num: int = 1) -> void:
	displayed_iteration = iter_num
	displayed_turn = turn_num
	progress_ratio = 0.0
	_refresh_visuals()


func set_displayed_turn(turn_num: int, iter_num: int = 1) -> void:
	displayed_iteration = iter_num
	displayed_turn = turn_num
	_sync_ring()


func _sync_ring() -> void:
	if _ring_canvas == null:
		return
	_ring_canvas.ratio = progress_ratio
	_ring_canvas.paused = is_paused
	_ring_canvas.iter_num = displayed_iteration
	_ring_canvas.turn_num = displayed_turn
	_ring_canvas.speed_idx = speed_level
	_ring_canvas.turns_per_sec = measured_turns_per_sec
	_ring_canvas.queue_redraw()


func _refresh_visuals() -> void:
	if _pause_btn == null:
		return
	if is_paused:
		_pause_btn.text = "Unpause (Space)"
		UiThemeHelper.style_button(_pause_btn, true, UiThemeHelper.ACCENT_PAUSED)
	else:
		_pause_btn.text = "Pause (Space)"
		UiThemeHelper.style_button(_pause_btn, false)

	for lvl_key in _speed_buttons.keys():
		var lvl: int = int(lvl_key)
		var btn: Button = _speed_buttons[lvl]
		UiThemeHelper.style_button(btn, lvl == speed_level, UiThemeHelper.ACCENT_OCHRE)

	var rate_note: String = "Turbo / Map Hidden" if speed_level == SPEED_MAX else (
		"%.1fs / turn" % float(SPEED_DURATIONS[speed_level])
	)
	var lvl_tag: String = "MAX" if speed_level == SPEED_MAX else ("Speed %d" % speed_level)
	_speed_caption.text = ("Paused | Set: %s (%s)" % [lvl_tag, rate_note]) if is_paused else (
		"Running | %s (%s)" % [lvl_tag, rate_note]
	)
	_refresh_prev_turn_button()
	_sync_ring()
