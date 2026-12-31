class_name SandboxHud
extends CanvasLayer

## Main sandbox HUD combining:
## 1. Top-center Iteration & Peaceful End Countdown banner.
## 2. Full-height Left Panel: compact Hovered Hex readout, large & compact Communities leaderboard,
##    and compressed Selected Community details & 3-column live trait editor underneath.
## 3. Top-right collapsible New Epoch / Log / Epoch Log drawer (right-anchored inward-growing).
## 4. Bottom-right Circular Turn Progress Bar + Prev Turn + Pause (Space) + Next Turn + Speeds 1-4 & MAX.
## 5. Center calm status card shown when MAX speed hides the map until paused.

signal regenerate_world_requested()
signal turn_step_requested()
signal turn_back_requested()
signal batch_turns_requested(budget_usec: int)
signal max_speed_active_changed(is_active: bool)
signal end_iteration_all_win_requested()
signal abandon_iteration_requested()
signal community_selected(community_id: int)

var simulation: Simulation = null
var config: SimConfig = null
var selected_community_id: int = -1
var hovered_tile_id: int = -1
var _trait_editing_locked: bool = false
var _dirty_live_trait_keys: Dictionary = {}
var _fast_ui_accum_sec: float = 0.0

# Top-center iteration banner & center MAX-speed overlay
var _iteration_banner_lbl: Label = null
var _max_speed_overlay: PanelContainer = null
var _max_speed_info_lbl: Label = null

# Left inspector, compact leaderboard & compressed live trait editor widgets
var _tile_info_lbl: Label = null
var _communities_header_lbl: Label = null
var _community_list_vbox: VBoxContainer = null
var _community_summary_lbl: Label = null
var _trait_edit_status_lbl: Label = null
var _trait_spins: Dictionary = {} # trait_key -> SpinBox
var _growth_value_lbl: Label = null
var _community_trace_lbl: RichTextLabel = null

# Right panels
var config_drawer: ConfigDrawer = null
var turn_timer: CircularTurnTimer = null


func _ready() -> void:
	_build_hud()


func bind_state(sim: Simulation, sim_config: SimConfig) -> void:
	simulation = sim
	config = sim_config

	config_drawer.bind_config(config)
	turn_timer.reset_for_new_world(simulation.current_turn, simulation.current_iteration)

	selected_community_id = 0 if not simulation.communities.is_empty() else -1
	_sync_trait_spins_from_selected_community()
	config_drawer.update_epoch_stats(simulation, true)
	refresh_all()


func on_new_iteration_started(new_selected_community: int) -> void:
	selected_community_id = new_selected_community
	hovered_tile_id = -1
	_sync_trait_spins_from_selected_community()
	config_drawer.update_epoch_stats(simulation, true)
	refresh_all()


func on_turn_stepped_back(iteration_changed: bool) -> void:
	if iteration_changed:
		selected_community_id = _find_first_alive_community_id()
		hovered_tile_id = -1
		config_drawer.update_epoch_stats(simulation, true)
	# Traits may have been live-edited since the restored turn, so the SpinBoxes must be re-synced.
	_sync_trait_spins_from_selected_community()
	refresh_all()


func refresh_all() -> void:
	if simulation == null:
		return
	turn_timer.set_displayed_turn(simulation.current_turn, simulation.current_iteration)
	turn_timer.set_can_step_back(simulation.can_step_back())
	_update_iteration_banner()
	_update_max_overlay_text()
	config_drawer.update_world_summary(simulation)
	_update_tile_info(hovered_tile_id)
	_rebuild_community_leaderboard()
	_update_selected_community_detail(false)
	config_drawer.update_epoch_stats(simulation, false)
	config_drawer.update_logs(simulation.recent_log_turns)


func refresh_after_fast_batch(delta_sec: float, iteration_rolled_over: bool) -> void:
	## Lightweight ~10 Hz HUD update during MAX turbo mode to prevent UI layout/button flicker.
	if simulation == null:
		return
	if iteration_rolled_over:
		selected_community_id = 0 if not simulation.communities.is_empty() else -1
	turn_timer.set_displayed_turn(simulation.current_turn, simulation.current_iteration)
	_fast_ui_accum_sec += delta_sec
	if _fast_ui_accum_sec < 0.10 and not iteration_rolled_over:
		return
	_fast_ui_accum_sec = 0.0
	_update_iteration_banner()
	_update_max_overlay_text()
	config_drawer.update_world_summary(simulation)
	config_drawer.update_epoch_stats(simulation, false)


func set_max_speed_overlay_visible(show_overlay: bool) -> void:
	if _max_speed_overlay != null:
		_max_speed_overlay.visible = show_overlay
	if show_overlay:
		_update_max_overlay_text()
	else:
		# Sync full inspector & live trait SpinBoxes immediately once MAX pauses or drops to Speed 1-4
		if simulation != null:
			var need_alive_pick: bool = (
				selected_community_id < 0
				or selected_community_id >= simulation.communities.size()
				or not simulation.communities[selected_community_id].alive
			)
			if need_alive_pick:
				selected_community_id = _find_first_alive_community_id()
				community_selected.emit(selected_community_id)
		_sync_trait_spins_from_selected_community()
		refresh_all()


func _find_first_alive_community_id() -> int:
	if simulation == null or simulation.communities.is_empty():
		return -1
	var best_id: int = -1
	var best_w: float = -INF
	for c in simulation.communities:
		if c.alive and c.wealth > best_w:
			best_w = c.wealth
			best_id = c.id
	return best_id if best_id != -1 else 0


func set_hovered_tile(tile_id: int) -> void:
	hovered_tile_id = tile_id
	_update_tile_info(tile_id)


func select_community(community_id: int) -> void:
	selected_community_id = community_id
	community_selected.emit(selected_community_id)
	_rebuild_community_leaderboard()
	_update_selected_community_detail(true)


func set_trait_editing_locked(locked: bool) -> void:
	_trait_editing_locked = locked
	if locked:
		for t_key in _dirty_live_trait_keys.keys():
			if _trait_spins.has(t_key):
				var sb: SpinBox = _trait_spins[t_key]
				sb.apply()
		_dirty_live_trait_keys.clear()
	_refresh_trait_spins_editable_state()


func is_trait_editing_enabled() -> bool:
	if _trait_editing_locked or simulation == null:
		return false
	if turn_timer != null and turn_timer.is_max_speed_running():
		return false
	if selected_community_id < 0 or selected_community_id >= simulation.communities.size():
		return false
	return simulation.communities[selected_community_id].alive


func _build_hud() -> void:
	var root := Control.new()
	root.anchor_left = 0.0
	root.anchor_top = 0.0
	root.anchor_right = 1.0
	root.anchor_bottom = 1.0
	root.offset_left = 0.0
	root.offset_top = 0.0
	root.offset_right = 0.0
	root.offset_bottom = 0.0
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_build_center_max_speed_overlay(root)
	_build_top_center_iteration_banner(root)
	_build_left_inspector_panel(root)
	_build_top_right_drawer(root)
	_build_bottom_right_timer(root)


func _build_center_max_speed_overlay(root: Control) -> void:
	_max_speed_overlay = PanelContainer.new()
	_max_speed_overlay.visible = false
	_max_speed_overlay.add_theme_stylebox_override(
		"panel",
		UiThemeHelper.make_panel_style(Color(0.13, 0.12, 0.10, 0.96), UiThemeHelper.ACCENT_OCHRE, 8, 18)
	)
	_max_speed_overlay.anchor_left = 0.5
	_max_speed_overlay.anchor_top = 0.5
	_max_speed_overlay.anchor_right = 0.5
	_max_speed_overlay.anchor_bottom = 0.5
	_max_speed_overlay.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_max_speed_overlay.grow_vertical = Control.GROW_DIRECTION_BOTH
	_max_speed_overlay.offset_left = -210.0
	_max_speed_overlay.offset_top = -65.0
	_max_speed_overlay.offset_right = 190.0
	_max_speed_overlay.offset_bottom = 65.0
	root.add_child(_max_speed_overlay)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 8)
	_max_speed_overlay.add_child(vb)

	var title_lbl: Label = UiThemeHelper.make_section_label("MAX SPEED — MAP HIDDEN UNTIL PAUSED", 15)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title_lbl)

	_max_speed_info_lbl = Label.new()
	_max_speed_info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_max_speed_info_lbl.add_theme_font_size_override("font_size", 13)
	_max_speed_info_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
	vb.add_child(_max_speed_info_lbl)

	var hint_lbl := Label.new()
	hint_lbl.text = "Press SPACE or click Pause (or select Speed 1–4) to reveal the map."
	hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_lbl.add_theme_font_size_override("font_size", 11)
	hint_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	vb.add_child(hint_lbl)


func _build_top_center_iteration_banner(root: Control) -> void:
	var banner := PanelContainer.new()
	banner.add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_PANEL, UiThemeHelper.ACCENT_OCHRE, 6, 7))
	banner.anchor_left = 0.5
	banner.anchor_top = 0.0
	banner.anchor_right = 0.5
	banner.anchor_bottom = 0.0
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner.offset_left = -235.0
	banner.offset_top = 12.0
	banner.offset_right = 165.0
	banner.offset_bottom = 46.0
	root.add_child(banner)

	_iteration_banner_lbl = Label.new()
	_iteration_banner_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_iteration_banner_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_iteration_banner_lbl.add_theme_font_size_override("font_size", 13)
	_iteration_banner_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
	banner.add_child(_iteration_banner_lbl)


func _build_left_inspector_panel(root: Control) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_PANEL, UiThemeHelper.BORDER_STONE, 6, 8))
	panel.anchor_left = 0.0
	panel.anchor_top = 0.0
	panel.anchor_right = 0.0
	panel.anchor_bottom = 1.0
	panel.offset_left = 12.0
	panel.offset_top = 12.0
	panel.offset_right = 336.0
	panel.offset_bottom = -12.0
	root.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	panel.add_child(vb)

	# 1. Compact Hovered Hex strip
	vb.add_child(UiThemeHelper.make_section_label("Hovered Hex", 12))
	_tile_info_lbl = Label.new()
	_tile_info_lbl.text = "Hover any hex on the map..."
	_tile_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tile_info_lbl.custom_minimum_size = Vector2(0.0, 24.0)
	_tile_info_lbl.add_theme_font_size_override("font_size", 10)
	_tile_info_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
	vb.add_child(_tile_info_lbl)

	vb.add_child(HSeparator.new())

	# 2. Large, compact Communities Leaderboard (sole vertical expander so it claims maximum height)
	_communities_header_lbl = UiThemeHelper.make_section_label("Communities (Ranked by Wealth)", 13)
	vb.add_child(_communities_header_lbl)

	var list_scroll := ScrollContainer.new()
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.custom_minimum_size = Vector2(0.0, 180.0)
	vb.add_child(list_scroll)

	_community_list_vbox = VBoxContainer.new()
	_community_list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_community_list_vbox.add_theme_constant_override("separation", 2)
	list_scroll.add_child(_community_list_vbox)

	vb.add_child(HSeparator.new())

	# 3. Compressed Selected Community details + 3x3 Live Trait Grid underneath
	var edit_hdr := HBoxContainer.new()
	vb.add_child(edit_hdr)
	var sec_lbl: Label = UiThemeHelper.make_section_label("Selected Community", 12)
	sec_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit_hdr.add_child(sec_lbl)

	_trait_edit_status_lbl = Label.new()
	_trait_edit_status_lbl.text = "Editable"
	_trait_edit_status_lbl.add_theme_font_size_override("font_size", 10)
	_trait_edit_status_lbl.add_theme_color_override("font_color", Color(0.48, 0.86, 0.54, 1.0))
	edit_hdr.add_child(_trait_edit_status_lbl)

	_community_summary_lbl = Label.new()
	_community_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_community_summary_lbl.add_theme_font_size_override("font_size", 10)
	_community_summary_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
	vb.add_child(_community_summary_lbl)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 5)
	grid.add_theme_constant_override("v_separation", 2)
	vb.add_child(grid)

	_trait_spins.clear()
	var defaults_ref := SimConfig.new()
	for t_key in SimConfig.TRAIT_KEYS:
		var t_meta: Dictionary = defaults_ref.trait_distributions[t_key]
		var capped_right: bool = bool(t_meta.get("capped_right", false))
		var tip_str: String = "%s\n%s" % [String(t_meta["label"]), String(t_meta.get("tooltip", ""))]

		var cell := VBoxContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.add_theme_constant_override("separation", 0)
		grid.add_child(cell)

		var cap := Label.new()
		cap.text = String(t_meta["short"])
		cap.tooltip_text = tip_str
		cap.mouse_filter = Control.MOUSE_FILTER_STOP
		cap.add_theme_font_size_override("font_size", 10)
		cap.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
		cell.add_child(cap)

		# step 0.01 so trait values always round to and display exactly two decimals (custom step 0.05 still applies)
		var sb := SafeSpinBox.new()
		sb.min_value = 0.0
		sb.max_value = 1.0 if capped_right else 1000.0
		sb.allow_greater = not capped_right
		sb.step = 0.01
		sb.tooltip_text = tip_str
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var le: LineEdit = sb.get_line_edit()
		le.add_theme_constant_override("minimum_character_width", 3)
		le.add_theme_font_size_override("font_size", 11)
		var captured_key: String = t_key
		sb.value_changed.connect(func(new_val: float) -> void:
			_dirty_live_trait_keys.erase(captured_key)
			_on_live_trait_edited(captured_key, new_val)
		)
		le.text_changed.connect(func(_txt: String) -> void:
			_dirty_live_trait_keys[captured_key] = true
		)
		le.text_submitted.connect(func(_txt: String) -> void:
			_dirty_live_trait_keys.erase(captured_key)
			le.release_focus()
		)
		cell.add_child(sb)
		_trait_spins[t_key] = sb

	# Read-only Growth card sits with the editable traits so it can be compared at a glance.
	var growth_cell := VBoxContainer.new()
	growth_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	growth_cell.add_theme_constant_override("separation", 0)
	grid.add_child(growth_cell)

	var growth_tip: String = (
		"Growth (read-only)\nWealth gained next turn = owned tile resources x productivity.\n"
		+ "It is shown here for comparison and cannot be edited."
	)
	var growth_cap := Label.new()
	growth_cap.text = "Growth"
	growth_cap.tooltip_text = growth_tip
	growth_cap.mouse_filter = Control.MOUSE_FILTER_STOP
	growth_cap.add_theme_font_size_override("font_size", 10)
	growth_cap.add_theme_color_override("font_color", UiThemeHelper.ACCENT_OCHRE)
	growth_cell.add_child(growth_cap)

	var growth_frame := PanelContainer.new()
	growth_frame.add_theme_stylebox_override(
		"panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_CARD, UiThemeHelper.BORDER_STONE, 3, 3)
	)
	growth_frame.tooltip_text = growth_tip
	growth_frame.custom_minimum_size = Vector2(0.0, 24.0)
	growth_cell.add_child(growth_frame)

	_growth_value_lbl = Label.new()
	_growth_value_lbl.text = "0"
	_growth_value_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_growth_value_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_growth_value_lbl.add_theme_font_size_override("font_size", 11)
	_growth_value_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	growth_frame.add_child(_growth_value_lbl)

	vb.add_child(UiThemeHelper.make_section_label("Last Decision Trace", 11))
	_community_trace_lbl = RichTextLabel.new()
	_community_trace_lbl.bbcode_enabled = false
	_community_trace_lbl.selection_enabled = true
	_community_trace_lbl.custom_minimum_size = Vector2(0.0, 34.0)
	_community_trace_lbl.add_theme_font_size_override("normal_font_size", 10)
	_community_trace_lbl.add_theme_color_override("default_color", UiThemeHelper.TEXT_PRIMARY)
	vb.add_child(_community_trace_lbl)


func _build_top_right_drawer(root: Control) -> void:
	config_drawer = ConfigDrawer.new()
	config_drawer.anchor_left = 1.0
	config_drawer.anchor_top = 0.0
	config_drawer.anchor_right = 1.0
	config_drawer.anchor_bottom = 1.0
	# GROW_DIRECTION_BEGIN ensures right-anchored panel NEVER expands past the right edge of the window!
	config_drawer.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	config_drawer.offset_left = -396.0
	config_drawer.offset_top = 12.0
	config_drawer.offset_right = -12.0
	config_drawer.offset_bottom = -268.0
	config_drawer.regenerate_requested.connect(func() -> void:
		regenerate_world_requested.emit()
	)
	config_drawer.peaceful_end_turns_changed.connect(func(new_turns: int) -> void:
		if simulation != null:
			simulation.set_peaceful_end_turns(new_turns)
		_update_iteration_banner()
	)
	root.add_child(config_drawer)


func _build_bottom_right_timer(root: Control) -> void:
	turn_timer = CircularTurnTimer.new()
	turn_timer.anchor_left = 1.0
	turn_timer.anchor_top = 1.0
	turn_timer.anchor_right = 1.0
	turn_timer.anchor_bottom = 1.0
	# GROW_DIRECTION_BEGIN on both axes keeps bottom-right timer strictly inside bottom-right margin!
	turn_timer.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	turn_timer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	turn_timer.offset_left = -312.0
	turn_timer.offset_top = -258.0
	turn_timer.offset_right = -12.0
	turn_timer.offset_bottom = -12.0
	turn_timer.turn_calculation_started.connect(func() -> void: set_trait_editing_locked(true))
	turn_timer.turn_triggered.connect(func() -> void: turn_step_requested.emit())
	turn_timer.turn_back_triggered.connect(func() -> void: turn_back_requested.emit())
	turn_timer.batch_turns_requested.connect(func(budget: int) -> void: batch_turns_requested.emit(budget))
	turn_timer.turn_calculation_finished.connect(func() -> void: set_trait_editing_locked(false))
	turn_timer.end_iteration_all_win_requested.connect(func() -> void: end_iteration_all_win_requested.emit())
	turn_timer.abandon_iteration_requested.connect(func() -> void: abandon_iteration_requested.emit())
	turn_timer.max_speed_active_changed.connect(func(active: bool) -> void:
		set_max_speed_overlay_visible(active)
		max_speed_active_changed.emit(active)
	)
	root.add_child(turn_timer)


func _update_iteration_banner() -> void:
	if _iteration_banner_lbl == null or simulation == null:
		return
	var limit: int = maxi(1, simulation.config.peaceful_end_turns)
	_iteration_banner_lbl.text = "ITERATION %d   |   Turn %d   |   Alive: %d / %d   |   Peaceful: %d / %d" % [
		simulation.current_iteration,
		simulation.current_turn,
		simulation.alive_community_count(),
		simulation.spawned_community_count,
		simulation.peaceful_turns,
		limit,
	]


func _update_max_overlay_text() -> void:
	if _max_speed_info_lbl == null or simulation == null or not _max_speed_overlay.visible:
		return
	var rate_val: int = int(round(turn_timer.measured_turns_per_sec)) if turn_timer != null else 0
	_max_speed_info_lbl.text = "Iteration #%d (Turn %d)   •   Completed Iterations: %d   •   ~%d turns/sec" % [
		simulation.current_iteration,
		simulation.current_turn,
		simulation.iteration_history.size(),
		rate_val,
	]


func _on_live_trait_edited(trait_key: String, new_val: float) -> void:
	if not is_trait_editing_enabled():
		return
	var comm: CommunityData = simulation.communities[selected_community_id]
	var clamped_val: float = config.clamp_trait_value(trait_key, new_val) if config != null else CommunityData.snap_value(maxf(0.0, new_val))
	comm.set(trait_key, clamped_val)

	# Growth and strength are derived, so they are recomputed cent-precise alongside the trait edit.
	if simulation.grid != null:
		comm.wealth_growth = CommunityData.snap_value(float(comm.total_tile_resources(simulation.grid.tiles)) * maxf(0.0, comm.productivity))
	comm.strength = CommunityData.snap_value(comm.wealth * (maxf(0.0, comm.militarism) * 0.01))

	_update_selected_community_summary_and_trace()
	_refresh_growth_readout()
	_rebuild_community_leaderboard()


func _refresh_growth_readout() -> void:
	## Growth is derived (resources x productivity), so it is displayed but never editable.
	if _growth_value_lbl == null:
		return
	if simulation == null or selected_community_id < 0 or selected_community_id >= simulation.communities.size():
		_growth_value_lbl.text = "—"
		return
	var comm: CommunityData = simulation.communities[selected_community_id]
	_growth_value_lbl.text = CommunityData.format_value_full(comm.wealth_growth)


func _sync_trait_spins_from_selected_community() -> void:
	_dirty_live_trait_keys.clear()
	if simulation == null or selected_community_id < 0 or selected_community_id >= simulation.communities.size():
		_refresh_trait_spins_editable_state()
		_refresh_growth_readout()
		return
	var comm: CommunityData = simulation.communities[selected_community_id]
	for t_key in _trait_spins.keys():
		var sb: SpinBox = _trait_spins[t_key]
		# Display exactly two decimals (the stored trait keeps full precision until the player edits it).
		sb.set_value_no_signal(snappedf(float(comm.get(t_key)), 0.01))
	_refresh_trait_spins_editable_state()
	_refresh_growth_readout()


func _refresh_trait_spins_editable_state() -> void:
	var can_edit: bool = is_trait_editing_enabled()
	for t_key in _trait_spins.keys():
		var sb: SpinBox = _trait_spins[t_key]
		sb.editable = can_edit

	if _trait_edit_status_lbl == null:
		return
	if turn_timer != null and turn_timer.is_max_speed_running():
		_trait_edit_status_lbl.text = "MAX Running"
		_trait_edit_status_lbl.add_theme_color_override("font_color", UiThemeHelper.ACCENT_PAUSED)
	elif _trait_editing_locked:
		_trait_edit_status_lbl.text = "Calculating..."
		_trait_edit_status_lbl.add_theme_color_override("font_color", UiThemeHelper.ACCENT_PAUSED)
	elif can_edit:
		_trait_edit_status_lbl.text = "Editable"
		_trait_edit_status_lbl.add_theme_color_override("font_color", Color(0.48, 0.86, 0.54, 1.0))
	else:
		_trait_edit_status_lbl.text = "Eliminated"
		_trait_edit_status_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)


func _update_tile_info(tile_id: int) -> void:
	if _tile_info_lbl == null or simulation == null or simulation.grid == null:
		return
	if tile_id < 0 or tile_id >= simulation.grid.total_hexes:
		_tile_info_lbl.text = "Hover any hex on the map (or click to inspect owner)."
		return
	var t: HexTileData = simulation.grid.tiles[tile_id]
	var owner_str: String = "Unowned"
	if t.owner_id != -1 and t.owner_id < simulation.communities.size():
		owner_str = simulation.communities[t.owner_id].community_name
	var res_part: String = (" • Res %d" % t.resource) if t.is_passable() else " • Impassable"
	var text_out: String = "Hex (%d, %d) — %s%s | Owner: %s" % [
		t.col, t.row, t.terrain_name(), res_part, owner_str
	]
	if not t.last_event_summary.is_empty():
		text_out += "\n" + t.last_event_summary
	_tile_info_lbl.text = text_out


func _rebuild_community_leaderboard() -> void:
	if _community_list_vbox == null or simulation == null:
		return
	for child in _community_list_vbox.get_children():
		child.queue_free()

	_communities_header_lbl.text = "Communities (%d / %d Alive)" % [
		simulation.alive_community_count(),
		simulation.communities.size(),
	]

	var sorted_communities: Array[CommunityData] = []
	for c in simulation.communities:
		sorted_communities.append(c)

	sorted_communities.sort_custom(func(a: CommunityData, b: CommunityData) -> bool:
		if a.alive != b.alive:
			return a.alive
		if not is_equal_approx(a.wealth, b.wealth):
			return a.wealth > b.wealth
		return a.id < b.id
	)

	for comm in sorted_communities:
		var row_btn := Button.new()
		row_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row_btn.add_theme_font_size_override("font_size", 11)
		var status_str: String = (
			"W:%s S:%s [%d]" % [
				CommunityData.format_wealth_readout(comm.wealth),
				CommunityData.format_wealth_readout(comm.strength),
				comm.owned_tile_ids.size()
			]
			if comm.alive else ("DEAD (T%d)" % comm.eliminated_on_turn)
		)
		var prefix_mark: String = "■ ★ " if comm.is_custom else "■ "
		var full_line: String = "%s%s — %s" % [prefix_mark, comm.community_name, status_str]
		row_btn.text = full_line
		if comm.alive:
			row_btn.tooltip_text = "%s, W:%s (+%s/t), S: %s, [Owns %d tiles]" % [
				comm.community_name,
				CommunityData.format_value_full(comm.wealth),
				CommunityData.format_value_full(comm.wealth_growth),
				CommunityData.format_value_full(comm.strength),
				comm.owned_tile_ids.size()
			]
		else:
			row_btn.tooltip_text = full_line
		UiThemeHelper.style_button(row_btn, comm.id == selected_community_id, comm.color, 6, 2)
		if not comm.alive:
			row_btn.modulate = Color(0.65, 0.62, 0.60, 0.80)
		else:
			row_btn.add_theme_color_override("font_color", comm.color.lightened(0.35))
		var cid: int = comm.id
		row_btn.pressed.connect(func() -> void: select_community(cid))
		_community_list_vbox.add_child(row_btn)


func _update_selected_community_detail(sync_spins: bool) -> void:
	if sync_spins:
		_sync_trait_spins_from_selected_community()
	else:
		_refresh_trait_spins_editable_state()
	_update_selected_community_summary_and_trace()


func _update_selected_community_summary_and_trace() -> void:
	if _community_summary_lbl == null or _community_trace_lbl == null or simulation == null:
		return
	_community_trace_lbl.clear()
	if selected_community_id < 0 or selected_community_id >= simulation.communities.size():
		_community_summary_lbl.text = "Click a community or owned hex to inspect and edit traits."
		return

	var comm: CommunityData = simulation.communities[selected_community_id]
	var state_tag: String = "ALIVE" if comm.alive else ("ELIMINATED (T%d)" % comm.eliminated_on_turn)
	var custom_tag: String = " [Custom]" if comm.is_custom else ""
	_community_summary_lbl.text = "%s%s (#%d) — %s\nW: %s | Growth: %s/t | Str: %s | Hexes: %d | Act: %s" % [
		comm.community_name,
		custom_tag,
		comm.id,
		state_tag,
		CommunityData.format_wealth_readout(comm.wealth),
		CommunityData.format_value_full(comm.wealth_growth),
		CommunityData.format_wealth_readout(comm.strength),
		comm.owned_tile_ids.size(),
		comm.last_action_type,
	]
	_community_trace_lbl.append_text(comm.last_decision_trace)
