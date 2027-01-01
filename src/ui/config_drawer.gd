class_name ConfigDrawer
extends PanelContainer

## Top-right collapsible panel with 3 tabs (ordered left-to-right):
## 1. New Epoch (default):
##    - Collapsible Map Seed & World Details segment
##    - Collapsible Trait Distributions segment (Normal Mean + Uniform checkbox per trait)
##    - Collapsible Custom Communities segment (+ Add, Dup, Del, Clear All)
##    - Generate New Epoch button section
## 2. Log: Live turn-by-turn claims, conquests, raids, and eliminations.
## 3. Epoch Log: Epoch-wide mean winner traits vs distribution means (% diff) + log of past iterations.

signal regenerate_requested()
signal peaceful_end_turns_changed(new_turns: int)
signal custom_communities_changed(new_count: int)

enum TabIndex {
	NEW_EPOCH = 0,
	LOG = 1,
	EPOCH_LOG = 2,
}

const EPOCH_SEED_TOOLTIP: String = (
	"Epoch Seed: Used as the very first Map Seed (Iteration 1). "
	+ "Subsequent iterations in the epoch will have a random world seed."
)

const COMMUNITY_CAP_TOOLTIP: String = (
	"Communities will be capped at the number of passable Ground hexes. "
	+ "After map generation, communities spawn strictly on passable tiles and any surplus communities are discarded."
)

const PEACEFUL_END_TOOLTIP: String = (
	"Peaceful End Turns: If no expansion or aggression occurs for this many consecutive turns, "
	+ "the iteration ends and all remaining communities are declared winners."
)

const UNIFORM_TRAIT_TOOLTIP: String = (
	"Uniform: Selecting this enforces all non-customized communities to have the exact Mean value for this trait."
)

var config: SimConfig = null

var _tab_new_epoch_btn: Button = null
var _tab_log_btn: Button = null
var _tab_epoch_log_btn: Button = null
var _collapse_btn: Button = null
var _body_container: Control = null

var _cfg_scroll: ScrollContainer = null
var _det_status_lbl: Label = null
var _world_summary_lbl: Label = null

var _map_section_toggle_btn: Button = null
var _map_section_body: VBoxContainer = null
var _map_section_expanded: bool = true

var _traits_section_toggle_btn: Button = null
var _traits_section_body: VBoxContainer = null
var _traits_section_expanded: bool = true

var _custom_section_toggle_btn: Button = null
var _custom_section_body: VBoxContainer = null
var _custom_section_expanded: bool = false
var _custom_list_vbox: VBoxContainer = null
var _custom_count_note_lbl: Label = null
var _ui_rng: SimRng = null

var _log_scroll: ScrollContainer = null
var _log_groups_vbox: VBoxContainer = null
var _log_tab_box: VBoxContainer = null
var _log_status_lbl: Label = null
var _log_plain_text: String = ""
var _log_last_turns: Array = []
var _log_last_signature: String = ""
var _log_turn_state: Dictionary = {} # "iter/turn" -> bool
var _log_entry_state: Dictionary = {} # "iter/turn#index" -> bool
var _pending_log_scroll_to_end: bool = false
var _log_scroll_gen: int = 0

const MAX_LOG_GROUPS_RENDERED: int = 12

var _epoch_box: VBoxContainer = null
var _epoch_summary_lbl: RichTextLabel = null
var _custom_winrate_lbl: RichTextLabel = null
var _iter_history_lbl: RichTextLabel = null
var _last_rendered_iter_count: int = -1
var _cached_epoch_clipboard: String = ""

var _active_tab: int = TabIndex.NEW_EPOCH
var _is_collapsed: bool = false
var _spin_refs: Dictionary = {} # key_path -> SpinBox
var _uniform_checks: Dictionary = {} # trait_key -> CheckBox


func _ready() -> void:
	_ui_rng = SimRng.new(int(Time.get_ticks_usec()) ^ 982451653)
	add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style())
	_build_ui()


func bind_config(sim_config: SimConfig) -> void:
	config = sim_config
	_last_rendered_iter_count = -1
	_sync_controls_from_config()
	_rebuild_custom_communities_ui()


func sync_peaceful_spin(turns_val: int) -> void:
	if _spin_refs.has("peaceful_end_turns"):
		var sb: SpinBox = _spin_refs["peaceful_end_turns"]
		sb.set_value_no_signal(float(turns_val))


func update_world_summary(sim: Simulation) -> void:
	if _world_summary_lbl == null or sim == null or sim.grid == null:
		return
	var msg: String = "Active: Iter %d | %d hexes (%d passable) | %d/%d alive" % [
		sim.current_iteration,
		sim.grid.total_hexes,
		sim.passable_tile_count,
		sim.alive_community_count(),
		sim.spawned_community_count,
	]
	if sim.discarded_community_count > 0:
		msg += " (%d discarded)" % sim.discarded_community_count
	_world_summary_lbl.text = msg


func open_custom_tab(add_one_immediately: bool = false) -> void:
	_switch_tab(TabIndex.NEW_EPOCH)
	_set_custom_section_expanded(true)
	if add_one_immediately:
		add_new_custom_community()
	else:
		_scroll_new_epoch_to_custom()


func add_new_custom_community() -> CustomCommunitySpec:
	if config == null:
		return null
	UiThemeHelper.commit_active_focus(self)
	var created: CustomCommunitySpec = config.create_random_custom_community(_ui_rng)
	_set_custom_section_expanded(true)
	_rebuild_custom_communities_ui()
	custom_communities_changed.emit(config.custom_communities.size())
	_scroll_new_epoch_to_custom()
	return created


func duplicate_custom_community(target_uid: int) -> CustomCommunitySpec:
	if config == null:
		return null
	UiThemeHelper.commit_active_focus(self)
	var dup: CustomCommunitySpec = config.duplicate_custom_community_by_uid(target_uid, _ui_rng)
	if dup == null:
		return null
	_set_custom_section_expanded(true)
	_rebuild_custom_communities_ui()
	custom_communities_changed.emit(config.custom_communities.size())
	_scroll_new_epoch_to_custom()
	return dup


func _scroll_new_epoch_to_custom() -> void:
	if _cfg_scroll != null and _custom_section_toggle_btn != null:
		_cfg_scroll.call_deferred("ensure_control_visible", _custom_section_toggle_btn)


func update_logs(log_turns: Array) -> void:
	## Rebuilds the collapsible Log tab from the simulation's per-turn log groups.
	if _log_groups_vbox == null:
		return
	_log_last_turns = log_turns
	var signature: String = _log_signature(log_turns)
	if signature == _log_last_signature:
		return
	_log_last_signature = signature

	for child in _log_groups_vbox.get_children():
		child.queue_free()

	_log_plain_text = _build_log_plain_text(log_turns)
	if log_turns.is_empty():
		_log_status_lbl.text = "No events yet."
		return

	var first_idx: int = maxi(0, log_turns.size() - MAX_LOG_GROUPS_RENDERED)
	var shown_events: int = 0
	for i in range(first_idx, log_turns.size()):
		shown_events += _add_log_group(log_turns[i], i == log_turns.size() - 1)
	_log_status_lbl.text = "Showing the last %d turn(s) with %d event(s). Click a turn header or a combat to expand it." % [
		log_turns.size() - first_idx, shown_events
	]
	_pending_log_scroll_to_end = true
	if _log_tab_box != null and _log_tab_box.visible:
		_schedule_scroll_log_to_end()


func set_all_log_expanded(expanded: bool) -> void:
	for key in _log_turn_state.keys():
		_log_turn_state[key] = expanded
	for key in _log_entry_state.keys():
		_log_entry_state[key] = expanded
	_log_last_signature = ""
	update_logs(_log_last_turns)


func _log_signature(log_turns: Array) -> String:
	if log_turns.is_empty():
		return "empty"
	var last_group: Dictionary = log_turns[log_turns.size() - 1]
	var last_entries: Array = last_group.get("entries", [])
	return "%d|%d|%d|%d|%s" % [
		log_turns.size(),
		int(last_group.get("iteration", -1)),
		int(last_group.get("turn", -1)),
		last_entries.size(),
		String(last_group.get("summary", "")),
	]


func _build_log_plain_text(log_turns: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for group in log_turns:
		var g: Dictionary = group
		parts.append("")
		parts.append("=== Iter %d | Turn %d ===" % [int(g.get("iteration", 1)), int(g.get("turn", 0))])
		var summary_text: String = String(g.get("summary", ""))
		if not summary_text.is_empty():
			parts.append(summary_text)
		for entry_item in g.get("entries", []):
			var entry: SimEvents.LogEntry = entry_item
			parts.append(entry.summary)
			if not entry.detail.is_empty():
				parts.append(entry.detail)
	return "\n".join(parts)


func _schedule_scroll_log_to_end() -> void:
	_log_scroll_gen += 1
	var my_gen: int = _log_scroll_gen
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if my_gen != _log_scroll_gen:
		return
	_apply_log_scroll_to_end()
	await get_tree().process_frame
	if my_gen != _log_scroll_gen:
		return
	_apply_log_scroll_to_end()
	if _log_tab_box != null and _log_tab_box.visible:
		_pending_log_scroll_to_end = false


func _apply_log_scroll_to_end() -> void:
	if _log_scroll == null:
		return
	var vbar: VScrollBar = _log_scroll.get_v_scroll_bar()
	var target_max: float = maxf(
		vbar.max_value if vbar != null else 0.0,
		_log_groups_vbox.size.y if _log_groups_vbox != null else 0.0
	)
	_log_scroll.scroll_vertical = int(ceilf(target_max))


func _add_log_group(group: Dictionary, is_newest: bool) -> int:
	var iter_num: int = int(group.get("iteration", 1))
	var turn_num: int = int(group.get("turn", 0))
	var entries: Array = group.get("entries", [])
	var key: String = "%d/%d" % [iter_num, turn_num]
	if not _log_turn_state.has(key):
		_log_turn_state[key] = is_newest
	var expanded: bool = bool(_log_turn_state[key])

	var event_count: int = entries.size()
	var turn_summary: String = String(group.get("summary", ""))
	var base_label: String = "Iter %d | Turn %d" % [iter_num, turn_num]
	if not turn_summary.is_empty():
		base_label += "   " + turn_summary

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(
		"panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_CARD, UiThemeHelper.BORDER_STONE, 4, 5)
	)
	_log_groups_vbox.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	panel.add_child(col)

	var header := Button.new()
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.text = ("v " if expanded else "> ") + base_label
	header.add_theme_font_size_override("font_size", 12)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.tooltip_text = "Show or hide every event of this turn."
	UiThemeHelper.style_button(header, expanded, UiThemeHelper.ACCENT_OCHRE)
	col.add_child(header)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	body.visible = expanded
	col.add_child(body)

	header.pressed.connect(func() -> void:
		var now_expanded: bool = not bool(_log_turn_state[key])
		_log_turn_state[key] = now_expanded
		body.visible = now_expanded
		header.text = ("v " if now_expanded else "> ") + base_label
		UiThemeHelper.style_button(header, now_expanded, UiThemeHelper.ACCENT_OCHRE)
	)

	for idx in range(entries.size()):
		_add_log_entry_row(body, entries[idx], key, idx)
	return event_count


func _add_log_entry_row(parent: VBoxContainer, entry: SimEvents.LogEntry, turn_key: String, idx: int) -> void:
	if entry.detail.is_empty():
		var only_lbl := Label.new()
		only_lbl.text = "- " + entry.summary
		only_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		only_lbl.add_theme_font_size_override("font_size", 11)
		only_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
		parent.add_child(only_lbl)
		return

	var key: String = "%s#%d" % [turn_key, idx]
	if not _log_entry_state.has(key):
		_log_entry_state[key] = true
	var expanded: bool = bool(_log_entry_state[key])

	var row := Button.new()
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.text = ("v " if expanded else "> ") + entry.summary
	row.add_theme_font_size_override("font_size", 11)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.tooltip_text = entry.summary + "\n(click to show or hide the calculation)"
	UiThemeHelper.style_button(row, false, UiThemeHelper.ACCENT_OCHRE)
	parent.add_child(row)

	var detail_box := VBoxContainer.new()
	detail_box.add_theme_constant_override("separation", 0)
	detail_box.visible = expanded
	parent.add_child(detail_box)

	for line in entry.detail.split("\n"):
		var line_lbl := Label.new()
		line_lbl.text = line
		line_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line_lbl.add_theme_font_size_override("font_size", 10)
		var blank: bool = line.strip_edges().is_empty()
		var is_heading: bool = (not blank) and (not line.begins_with(" "))
		var colour: Color = UiThemeHelper.TEXT_MUTED
		var is_calc_line: bool = line.begins_with("  ") and (line.contains("=") or line.begins_with("  Took ") or line.begins_with("  Dealt ") or line.begins_with("  Looted ") or line.begins_with("  Lost "))
		if is_heading:
			colour = UiThemeHelper.ACCENT_OCHRE
		elif is_calc_line:
			colour = UiThemeHelper.TEXT_PRIMARY
		line_lbl.add_theme_color_override("font_color", colour)
		detail_box.add_child(line_lbl)

	row.pressed.connect(func() -> void:
		var now_expanded: bool = not bool(_log_entry_state[key])
		_log_entry_state[key] = now_expanded
		detail_box.visible = now_expanded
		row.text = ("v " if now_expanded else "> ") + entry.summary
	)


func update_epoch_stats(sim: Simulation, force: bool = false) -> void:
	if _epoch_summary_lbl == null or _iter_history_lbl == null or sim == null:
		return
	var completed_count: int = sim.iteration_history.size()
	if not force and completed_count == _last_rendered_iter_count:
		return
	_last_rendered_iter_count = completed_count

	_epoch_summary_lbl.clear()
	if _custom_winrate_lbl != null:
		_custom_winrate_lbl.clear()
	_iter_history_lbl.clear()

	var custom_rates: Array = sim.get_epoch_custom_win_rates()
	var custom_wr_text: String = _format_custom_win_rates_block(custom_rates)
	if _custom_winrate_lbl != null:
		_custom_winrate_lbl.append_text(custom_wr_text)
		var row_count: int = maxi(1, custom_rates.size())
		_custom_winrate_lbl.custom_minimum_size = Vector2(280.0, minf(96.0, float(row_count) * 18.0 + 4.0))

	if completed_count == 0:
		var active_custom: int = custom_rates.size()
		var custom_line: String = (
			"Active Custom Communities in Epoch: %d\n" % active_custom if active_custom > 0 else ""
		)
		var waiting_txt: String = (
			"Current Epoch - Iteration %d in progress.\n" % sim.current_iteration
			+ custom_line
			+ "0 iterations completed so far.\n\n"
			+ "When 1 community remains (or %d peaceful turns pass without expansion or aggression), " % sim.config.peaceful_end_turns
			+ "winner trait means vs distribution means (% diff) will appear here."
		)
		_epoch_summary_lbl.append_text(waiting_txt)
		_iter_history_lbl.append_text("No completed iterations in this epoch yet.")
		_cached_epoch_clipboard = waiting_txt + "\n\n=== CUSTOM COMMUNITY WIN RATE ===\n" + custom_wr_text
		return

	var em: Dictionary = sim.get_epoch_winner_trait_means()
	var dist_means: Dictionary = {}
	for t_key in SimConfig.TRAIT_KEYS:
		dist_means[t_key] = sim.get_epoch_distribution_mean(t_key)

	var header_line: String = "Completed Iterations: %d   |   Total Winners: %d\n--- Epoch Mean Traits (Winners vs Dist Mean, %% Diff) ---" % [
		completed_count, sim.epoch_total_winners
	]
	var bbcode_body: String = _format_epoch_comparison_block(em, dist_means, true)
	var plain_body: String = _format_epoch_comparison_block(em, dist_means, false)

	_epoch_summary_lbl.append_text(header_line + "\n" + bbcode_body)
	var epoch_plain_str: String = header_line + "\n" + plain_body

	var hist_blocks: PackedStringArray = PackedStringArray()
	for idx in range(completed_count - 1, -1, -1):
		var rec: SimEvents.IterationSummary = sim.iteration_history[idx]
		var win_names: String = ", ".join(rec.winner_names) if not rec.winner_names.is_empty() else "None"
		var block_lines: PackedStringArray = PackedStringArray([
			"Iter #%d - %s (Turn %d)" % [rec.iteration_number, rec.end_reason, rec.end_turn],
			"Winners (%d): %s" % [rec.winner_count, win_names],
			_format_trait_means_compact(rec.winner_trait_means) if rec.winner_count > 0 else "No surviving winners.",
			"----------------------------------------",
		])
		hist_blocks.append("\n".join(block_lines))

	var hist_str: String = "\n".join(hist_blocks)
	_iter_history_lbl.append_text(hist_str)
	_cached_epoch_clipboard = (
		"=== EPOCH SUMMARY ===\n" + epoch_plain_str
		+ "\n\n=== CUSTOM COMMUNITY WIN RATE ===\n" + custom_wr_text
		+ "\n\n=== ITERATION LOG ===\n" + hist_str
	)


static func _format_custom_win_rates_block(custom_rates: Array) -> String:
	if custom_rates.is_empty():
		return "No custom communities in this epoch."
	var lines: PackedStringArray = PackedStringArray()
	for entry in custom_rates:
		var c_name: String = String(entry["name"])
		var wins: int = int(entry["wins"])
		var total_iters: int = int(entry["total_iterations"])
		var pct: float = float(entry["win_pct"])
		var pct_str: String = (
			"%d%%" % int(round(pct)) if is_equal_approx(pct, round(pct)) else "%.1f%%" % pct
		)
		lines.append("* %s: %d/%d, %s" % [c_name, wins, total_iters, pct_str])
	return "\n".join(lines)


static func _format_epoch_comparison_block(winner_means: Dictionary, dist_means: Dictionary, use_bbcode: bool) -> String:
	const DISPLAY_SPECS: Array = [
		["productivity", "Productivity", "%.2f"],
		["militarism", "Militarism", "%.2f"],
		["aggressiveness", "Aggressiveness", "%.2f"],
		["grabbiness", "Grabbiness", "%.2f"],
		["devastation", "Devastation", "%.2f"],
		["pillage_effectiveness", "Pillage Effectiveness", "%.2f"],
		["raid_bias", "Raid Bias", "%.2f"],
		["raiding_mobility", "Raiding Mobility", "%.2f"],
		["payoff_horizon", "Payoff Horizon", "%.2f"],
	]
	var lines: PackedStringArray = PackedStringArray()
	for spec in DISPLAY_SPECS:
		var t_key: String = String(spec[0])
		var label_str: String = String(spec[1])
		var num_fmt: String = String(spec[2])
		var w_val: float = float(winner_means.get(t_key, 0.0))
		var d_val: float = float(dist_means.get(t_key, 0.0))
		var diff_str: String = ""
		if absf(d_val) > 1e-9:
			var pct_diff: float = ((w_val - d_val) / d_val) * 100.0
			var raw_pct: String = "%+.1f%%" % pct_diff
			if use_bbcode:
				if pct_diff > 0.005:
					diff_str = "[color=#66dd77]%s[/color]" % raw_pct
				elif pct_diff < -0.005:
					diff_str = "[color=#ee6655]%s[/color]" % raw_pct
				else:
					diff_str = raw_pct
			else:
				diff_str = raw_pct
		else:
			diff_str = "n/a" if absf(w_val) > 1e-9 else "+0.0%"
		lines.append("%s: %s (%s, %s)" % [label_str, num_fmt % w_val, num_fmt % d_val, diff_str])
	return "\n".join(lines)


static func _format_trait_means_compact(m: Dictionary) -> String:
	return (
		"Means -> Prod:%.2f | Mil:%.2f | Aggr:%.2f | Grab:%.2f\n" % [
			float(m.get("productivity", 0.0)),
			float(m.get("militarism", 0.0)),
			float(m.get("aggressiveness", 0.0)),
			float(m.get("grabbiness", 0.0)),
		]
		+ "         Dev:%.2f | Pill:%.2f | RBias:%.2f | RMob:%.2f | Horiz:%.2f" % [
			float(m.get("devastation", 0.0)),
			float(m.get("pillage_effectiveness", 0.0)),
			float(m.get("raid_bias", 0.0)),
			float(m.get("raiding_mobility", 0.0)),
			float(m.get("payoff_horizon", 0.0)),
		]
	)


func _build_ui() -> void:
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	add_child(outer)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	outer.add_child(header)

	# Tab order (left-to-right): New Epoch (default) | Log | Epoch Log
	_tab_new_epoch_btn = Button.new()
	_tab_new_epoch_btn.text = "New Epoch"
	_tab_new_epoch_btn.tooltip_text = "Map Seed & World Details, Trait Distributions, Custom Communities & Generate Epoch"
	_tab_new_epoch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_new_epoch_btn.pressed.connect(func() -> void: _switch_tab(TabIndex.NEW_EPOCH))
	header.add_child(_tab_new_epoch_btn)

	_tab_log_btn = Button.new()
	_tab_log_btn.text = "Log"
	_tab_log_btn.tooltip_text = "Live Turn Event Log"
	_tab_log_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_log_btn.pressed.connect(func() -> void: _switch_tab(TabIndex.LOG))
	header.add_child(_tab_log_btn)

	_tab_epoch_log_btn = Button.new()
	_tab_epoch_log_btn.text = "Epoch Log"
	_tab_epoch_log_btn.tooltip_text = "Epoch Winner Averages & Past Iterations Log"
	_tab_epoch_log_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_epoch_log_btn.pressed.connect(func() -> void: _switch_tab(TabIndex.EPOCH_LOG))
	header.add_child(_tab_epoch_log_btn)

	_collapse_btn = Button.new()
	_collapse_btn.text = "-"
	_collapse_btn.custom_minimum_size = Vector2(26.0, 26.0)
	_collapse_btn.tooltip_text = "Collapse / Expand drawer"
	UiThemeHelper.style_button(_collapse_btn, false)
	_collapse_btn.pressed.connect(_toggle_collapse)
	header.add_child(_collapse_btn)

	_body_container = VBoxContainer.new()
	_body_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_body_container)

	# --- Tab 0 (Default, Left-most): New Epoch ---
	_cfg_scroll = ScrollContainer.new()
	_cfg_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_cfg_scroll.custom_minimum_size = Vector2(280.0, 180.0)
	_body_container.add_child(_cfg_scroll)

	var cfg_vbox := VBoxContainer.new()
	cfg_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cfg_vbox.add_theme_constant_override("separation", 6)
	_cfg_scroll.add_child(cfg_vbox)

	# 1. Collapsible Segment: Map Seed & World Details
	_build_map_details_section(cfg_vbox)
	cfg_vbox.add_child(HSeparator.new())

	# 2. Collapsible Segment: Trait Distributions (Normal Mean + Uniform checkbox)
	_build_trait_distributions_section(cfg_vbox)
	cfg_vbox.add_child(HSeparator.new())

	# 3. Collapsible Segment: Custom Communities
	_build_custom_communities_section(cfg_vbox)
	cfg_vbox.add_child(HSeparator.new())

	# 4. Generate Button Section
	_build_generate_section(cfg_vbox)

	# --- Tab 1 (Middle): Log ---
	var log_box := VBoxContainer.new()
	log_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_box.add_theme_constant_override("separation", 5)
	_body_container.add_child(log_box)
	_log_tab_box = log_box

	var log_bar := HBoxContainer.new()
	log_bar.add_theme_constant_override("separation", 5)
	log_box.add_child(log_bar)

	var expand_all_btn := Button.new()
	expand_all_btn.text = "Expand All"
	expand_all_btn.tooltip_text = "Expand every turn and every combat in the log."
	expand_all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(expand_all_btn, false)
	expand_all_btn.pressed.connect(func() -> void: set_all_log_expanded(true))
	log_bar.add_child(expand_all_btn)

	var collapse_all_btn := Button.new()
	collapse_all_btn.text = "Collapse All"
	collapse_all_btn.tooltip_text = "Collapse every turn and every combat in the log."
	collapse_all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(collapse_all_btn, false)
	collapse_all_btn.pressed.connect(func() -> void: set_all_log_expanded(false))
	log_bar.add_child(collapse_all_btn)

	var copy_log_btn := Button.new()
	copy_log_btn.text = "Copy Log"
	copy_log_btn.tooltip_text = "Copy the full plain-text log (all turns and calculations) to the clipboard."
	UiThemeHelper.style_button(copy_log_btn, false)
	copy_log_btn.pressed.connect(func() -> void:
		if not _log_plain_text.is_empty():
			DisplayServer.clipboard_set(_log_plain_text)
	)
	log_bar.add_child(copy_log_btn)

	_log_status_lbl = Label.new()
	_log_status_lbl.text = "No events yet."
	_log_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log_status_lbl.add_theme_font_size_override("font_size", 11)
	_log_status_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	log_box.add_child(_log_status_lbl)

	_log_scroll = ScrollContainer.new()
	_log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_scroll.custom_minimum_size = Vector2(280.0, 180.0)
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log_scroll.visible = true
	_log_scroll.get_v_scroll_bar().changed.connect(func() -> void:
		if _pending_log_scroll_to_end and _log_tab_box != null and _log_tab_box.visible:
			_apply_log_scroll_to_end()
	)
	log_box.add_child(_log_scroll)

	_log_groups_vbox = VBoxContainer.new()
	_log_groups_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_groups_vbox.add_theme_constant_override("separation", 3)
	_log_scroll.add_child(_log_groups_vbox)

	# --- Tab 2 (Right-most): Epoch Log ---
	_epoch_box = VBoxContainer.new()
	_epoch_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_epoch_box.add_theme_constant_override("separation", 6)
	_body_container.add_child(_epoch_box)

	var ep_hdr_row := HBoxContainer.new()
	_epoch_box.add_child(ep_hdr_row)
	var ep_title: Label = UiThemeHelper.make_section_label("Epoch Winner Averages", 13)
	ep_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ep_hdr_row.add_child(ep_title)

	var copy_btn := Button.new()
	copy_btn.text = "Copy Report"
	copy_btn.tooltip_text = "Copy current epoch averages and iteration log to clipboard."
	UiThemeHelper.style_button(copy_btn, false)
	copy_btn.pressed.connect(func() -> void:
		if not _cached_epoch_clipboard.is_empty():
			DisplayServer.clipboard_set(_cached_epoch_clipboard)
	)
	ep_hdr_row.add_child(copy_btn)

	var summary_card := PanelContainer.new()
	summary_card.add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_CARD, UiThemeHelper.BORDER_STONE, 4, 7))
	_epoch_box.add_child(summary_card)

	_epoch_summary_lbl = RichTextLabel.new()
	_epoch_summary_lbl.bbcode_enabled = true
	_epoch_summary_lbl.selection_enabled = true
	_epoch_summary_lbl.fit_content = true
	_epoch_summary_lbl.scroll_active = false
	_epoch_summary_lbl.custom_minimum_size = Vector2(280.0, 140.0)
	_epoch_summary_lbl.add_theme_font_size_override("normal_font_size", 11)
	_epoch_summary_lbl.add_theme_color_override("default_color", UiThemeHelper.TEXT_PRIMARY)
	summary_card.add_child(_epoch_summary_lbl)

	_epoch_box.add_child(UiThemeHelper.make_section_label("Custom Community Win Rate", 13))

	var custom_wr_card := PanelContainer.new()
	custom_wr_card.add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_CARD, UiThemeHelper.BORDER_STONE, 4, 6))
	_epoch_box.add_child(custom_wr_card)

	_custom_winrate_lbl = RichTextLabel.new()
	_custom_winrate_lbl.bbcode_enabled = false
	_custom_winrate_lbl.selection_enabled = true
	_custom_winrate_lbl.scroll_active = true
	_custom_winrate_lbl.custom_minimum_size = Vector2(280.0, 22.0)
	_custom_winrate_lbl.add_theme_font_size_override("normal_font_size", 11)
	_custom_winrate_lbl.add_theme_color_override("default_color", UiThemeHelper.TEXT_PRIMARY)
	custom_wr_card.add_child(_custom_winrate_lbl)

	_epoch_box.add_child(UiThemeHelper.make_section_label("Past Iterations Log (Current Epoch)", 13))

	_iter_history_lbl = RichTextLabel.new()
	_iter_history_lbl.bbcode_enabled = false
	_iter_history_lbl.selection_enabled = true
	_iter_history_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_iter_history_lbl.custom_minimum_size = Vector2(280.0, 96.0)
	_iter_history_lbl.add_theme_font_size_override("normal_font_size", 11)
	_iter_history_lbl.add_theme_color_override("default_color", UiThemeHelper.TEXT_PRIMARY)
	_epoch_box.add_child(_iter_history_lbl)

	_switch_tab(TabIndex.NEW_EPOCH)


func _build_map_details_section(parent: VBoxContainer) -> void:
	_map_section_toggle_btn = Button.new()
	_map_section_toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_map_section_toggle_btn.tooltip_text = "Expand / collapse map seed, hex count, community count, and world parameters."
	_map_section_toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(_map_section_toggle_btn, false, UiThemeHelper.ACCENT_OCHRE)
	_map_section_toggle_btn.pressed.connect(func() -> void:
		_set_map_section_expanded(not _map_section_expanded)
	)
	parent.add_child(_map_section_toggle_btn)

	_map_section_body = VBoxContainer.new()
	_map_section_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_section_body.add_theme_constant_override("separation", 4)
	_map_section_body.visible = _map_section_expanded
	parent.add_child(_map_section_body)

	# Epoch Seed + Dice button
	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 5)
	_map_section_body.add_child(seed_row)

	var seed_lbl := Label.new()
	seed_lbl.text = "Epoch Seed (?)"
	seed_lbl.tooltip_text = EPOCH_SEED_TOOLTIP
	seed_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	seed_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_lbl.add_theme_font_size_override("font_size", 12)
	seed_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
	seed_row.add_child(seed_lbl)

	var seed_sb := SafeSpinBox.new()
	seed_sb.min_value = 0.0
	seed_sb.max_value = 999999999.0
	seed_sb.step = 1.0
	seed_sb.tooltip_text = EPOCH_SEED_TOOLTIP
	seed_sb.custom_minimum_size = Vector2(106.0, 24.0)
	seed_sb.get_line_edit().add_theme_constant_override("minimum_character_width", 5)
	seed_sb.value_changed.connect(func(v: float) -> void:
		if config != null:
			config.world_seed = maxi(0, int(round(v)))
	)
	seed_sb.get_line_edit().text_submitted.connect(func(_txt: String) -> void:
		seed_sb.get_line_edit().release_focus()
	)
	seed_row.add_child(seed_sb)
	_spin_refs["world_seed"] = seed_sb

	var dice_btn := Button.new()
	dice_btn.text = "Dice"
	dice_btn.tooltip_text = "Roll a random base seed for the next epoch"
	UiThemeHelper.style_button(dice_btn, false)
	dice_btn.pressed.connect(func() -> void:
		var new_s: int = int(Time.get_ticks_usec() % 900000000) + 100
		seed_sb.value = float(new_s)
		if config != null:
			config.world_seed = new_s
	)
	seed_row.add_child(dice_btn)

	_add_int_param_row(
		_map_section_body,
		"Hexes (max 864)",
		"hex_count",
		1,
		SimConfig.MAX_HEX_COUNT,
		"Total hexes in the world grid (capped at 864)."
	)
	_add_int_param_row(
		_map_section_body,
		"Communities (?)",
		"requested_community_count",
		1,
		SimConfig.MAX_HEX_COUNT,
		COMMUNITY_CAP_TOOLTIP
	)
	_add_int_param_row(
		_map_section_body,
		"Peaceful End Turns (?)",
		"peaceful_end_turns",
		1,
		10000,
		PEACEFUL_END_TOOLTIP
	)
	_add_param_row(_map_section_body, "Initial Wealth", "initial_wealth", 0.5, 500.0, 0.5)
	_add_param_row(_map_section_body, "Water Ratio", "water_ratio", 0.0, 0.80, 0.02)
	_add_param_row(_map_section_body, "Mountain Ratio", "mountain_ratio", 0.0, 0.80, 0.02)
	_add_param_row(
		_map_section_body,
		"Econ Gain Sensitivity (k_econ)",
		"k_econ",
		0.0,
		3.0,
		0.05,
		"Higher = more profit-driven when choosing between raiding and conquering (more likely to pick whichever pays more). At 0, only Raid Bias matters."
	)
	_add_param_row(
		_map_section_body,
		"Neg-Raid Aggr Threshold",
		"spite_raid_threshold",
		0.1,
		0.95,
		0.05,
		"Minimum Aggressiveness required before a community may launch raids with negative expected profit."
	)
	_add_param_row(
		_map_section_body,
		"Max Neg-Raid Loss Ratio",
		"max_spite_loss_ratio",
		0.05,
		1.0,
		0.05,
		"Max raid loss (fraction of wealth) tolerated at Aggressiveness 1.0; lower Aggressiveness scales this tolerance down."
	)

	_world_summary_lbl = Label.new()
	_world_summary_lbl.add_theme_font_size_override("font_size", 11)
	_world_summary_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	_world_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_section_body.add_child(_world_summary_lbl)

	_update_map_toggle_label()


func _set_map_section_expanded(expanded: bool) -> void:
	_map_section_expanded = expanded
	if _map_section_body != null:
		_map_section_body.visible = expanded
	_update_map_toggle_label()


func _update_map_toggle_label() -> void:
	if _map_section_toggle_btn == null:
		return
	var arrow: String = "v" if _map_section_expanded else ">"
	_map_section_toggle_btn.text = "%s Map Seed & World Details" % arrow


func _build_trait_distributions_section(parent: VBoxContainer) -> void:
	_traits_section_toggle_btn = Button.new()
	_traits_section_toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_traits_section_toggle_btn.tooltip_text = "Expand / collapse trait distribution means and Uniform enforcement checkboxes."
	_traits_section_toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(_traits_section_toggle_btn, false, UiThemeHelper.ACCENT_OCHRE)
	_traits_section_toggle_btn.pressed.connect(func() -> void:
		_set_traits_section_expanded(not _traits_section_expanded)
	)
	parent.add_child(_traits_section_toggle_btn)

	_traits_section_body = VBoxContainer.new()
	_traits_section_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_traits_section_body.add_theme_constant_override("separation", 5)
	_traits_section_body.visible = _traits_section_expanded
	parent.add_child(_traits_section_body)

	var hint_lbl := Label.new()
	hint_lbl.text = "Normal distribution by Mean (tick Uniform to lock all non-custom communities to Mean)."
	hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_lbl.add_theme_font_size_override("font_size", 10)
	hint_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	_traits_section_body.add_child(hint_lbl)

	var defaults_ref := SimConfig.new()
	for t_key in SimConfig.TRAIT_KEYS:
		var t_info: Dictionary = defaults_ref.trait_distributions[t_key]
		var capped_right: bool = bool(t_info.get("capped_right", false))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		_traits_section_body.add_child(row)

		var t_lbl := Label.new()
		t_lbl.text = String(t_info["label"])
		t_lbl.tooltip_text = String(t_info.get("tooltip", ""))
		t_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
		t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t_lbl.add_theme_font_size_override("font_size", 11)
		t_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY)
		row.add_child(t_lbl)

		var uniform_chk := CheckBox.new()
		uniform_chk.text = "Uniform"
		UiThemeHelper.style_checkbox(uniform_chk)
		uniform_chk.tooltip_text = UNIFORM_TRAIT_TOOLTIP
		uniform_chk.add_theme_font_size_override("font_size", 10)
		uniform_chk.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
		var captured_key: String = t_key
		uniform_chk.toggled.connect(func(pressed: bool) -> void:
			if config != null and config.trait_distributions.has(captured_key):
				var d: Dictionary = config.trait_distributions[captured_key]
				d["uniform"] = pressed
		)
		row.add_child(uniform_chk)
		_uniform_checks[t_key] = uniform_chk

		var mean_lbl := Label.new()
		mean_lbl.text = "Mean:"
		mean_lbl.add_theme_font_size_override("font_size", 10)
		mean_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
		row.add_child(mean_lbl)

		_add_trait_mean_spin(row, t_key, capped_right, String(t_info.get("tooltip", "")))

	_update_traits_toggle_label()


func _set_traits_section_expanded(expanded: bool) -> void:
	_traits_section_expanded = expanded
	if _traits_section_body != null:
		_traits_section_body.visible = expanded
	_update_traits_toggle_label()


func _update_traits_toggle_label() -> void:
	if _traits_section_toggle_btn == null:
		return
	var arrow: String = "v" if _traits_section_expanded else ">"
	_traits_section_toggle_btn.text = "%s Trait Distributions" % arrow


func _build_custom_communities_section(parent: VBoxContainer) -> void:
	_custom_section_toggle_btn = Button.new()
	_custom_section_toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_custom_section_toggle_btn.tooltip_text = "Expand / collapse predetermined custom communities queued for the next epoch."
	_custom_section_toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(_custom_section_toggle_btn, false, UiThemeHelper.ACCENT_OCHRE)
	_custom_section_toggle_btn.pressed.connect(func() -> void:
		_set_custom_section_expanded(not _custom_section_expanded)
	)
	parent.add_child(_custom_section_toggle_btn)

	_custom_section_body = VBoxContainer.new()
	_custom_section_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_section_body.add_theme_constant_override("separation", 6)
	_custom_section_body.visible = _custom_section_expanded
	parent.add_child(_custom_section_body)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 6)
	_custom_section_body.add_child(top_bar)

	var add_btn := Button.new()
	add_btn.text = "+ Add Community"
	add_btn.tooltip_text = "Add a custom community (rolled from default distribution stats) to next epoch's settings."
	add_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(add_btn, true)
	add_btn.pressed.connect(func() -> void: add_new_custom_community())
	top_bar.add_child(add_btn)

	var clear_all_btn := Button.new()
	clear_all_btn.text = "Clear All"
	clear_all_btn.tooltip_text = "Remove all queued custom communities for next epoch."
	UiThemeHelper.style_button(clear_all_btn, false)
	clear_all_btn.pressed.connect(func() -> void:
		if config != null and not config.custom_communities.is_empty():
			config.custom_communities.clear()
			_rebuild_custom_communities_ui()
			custom_communities_changed.emit(0)
	)
	top_bar.add_child(clear_all_btn)

	_custom_count_note_lbl = Label.new()
	_custom_count_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_custom_count_note_lbl.add_theme_font_size_override("font_size", 11)
	_custom_count_note_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	_custom_section_body.add_child(_custom_count_note_lbl)

	_custom_list_vbox = VBoxContainer.new()
	_custom_list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_list_vbox.add_theme_constant_override("separation", 6)
	_custom_section_body.add_child(_custom_list_vbox)

	_update_custom_toggle_label(0)


func _build_generate_section(parent: VBoxContainer) -> void:
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	parent.add_child(btn_row)

	var apply_regen_btn := Button.new()
	apply_regen_btn.text = "Generate New Epoch"
	apply_regen_btn.tooltip_text = "Reset iterations and start a new epoch with these map settings, trait distributions, and custom communities."
	apply_regen_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiThemeHelper.style_button(apply_regen_btn, true)
	apply_regen_btn.pressed.connect(_on_generate_new_epoch_pressed)
	btn_row.add_child(apply_regen_btn)

	var reset_def_btn := Button.new()
	reset_def_btn.text = "Reset Defaults"
	reset_def_btn.tooltip_text = "Reset world constants, trait means, and Uniform flags to defaults (keeps seed, map counts, and custom communities)."
	UiThemeHelper.style_button(reset_def_btn, false)
	reset_def_btn.pressed.connect(_on_reset_defaults)
	btn_row.add_child(reset_def_btn)

	var det_btn := Button.new()
	det_btn.text = "Verify 60-Turn Determinism"
	UiThemeHelper.style_button(det_btn, false)
	det_btn.pressed.connect(_run_live_determinism_check)
	parent.add_child(det_btn)

	_det_status_lbl = Label.new()
	_det_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_det_status_lbl.add_theme_font_size_override("font_size", 11)
	_det_status_lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	parent.add_child(_det_status_lbl)


func _on_generate_new_epoch_pressed() -> void:
	UiThemeHelper.commit_active_focus(self)
	if config != null:
		if _spin_refs.has("world_seed"):
			config.world_seed = maxi(0, int(round((_spin_refs["world_seed"] as SpinBox).value)))
		if _spin_refs.has("hex_count"):
			var hc_sb: SpinBox = _spin_refs["hex_count"]
			config.hex_count = clampi(int(round(hc_sb.value)), 1, SimConfig.MAX_HEX_COUNT)
			hc_sb.set_value_no_signal(float(config.hex_count))
		if _spin_refs.has("requested_community_count"):
			config.requested_community_count = maxi(1, int(round((_spin_refs["requested_community_count"] as SpinBox).value)))
		if _spin_refs.has("peaceful_end_turns"):
			config.peaceful_end_turns = maxi(1, int(round((_spin_refs["peaceful_end_turns"] as SpinBox).value)))
		for t_key in SimConfig.TRAIT_KEYS:
			if _uniform_checks.has(t_key) and config.trait_distributions.has(t_key):
				var chk: CheckBox = _uniform_checks[t_key]
				config.trait_distributions[t_key]["uniform"] = chk.button_pressed
	regenerate_requested.emit()


func _set_custom_section_expanded(expanded: bool) -> void:
	_custom_section_expanded = expanded
	if _custom_section_body != null:
		_custom_section_body.visible = expanded
	var count: int = config.custom_communities.size() if config != null else 0
	_update_custom_toggle_label(count)


func _update_custom_toggle_label(count: int) -> void:
	if _custom_section_toggle_btn == null:
		return
	var arrow: String = "v" if _custom_section_expanded else ">"
	_custom_section_toggle_btn.text = "%s Custom Communities (%d)" % [arrow, count]


func _rebuild_custom_communities_ui() -> void:
	if _custom_list_vbox == null:
		return
	for child in _custom_list_vbox.get_children():
		child.queue_free()

	var count: int = config.custom_communities.size() if config != null else 0
	_update_custom_toggle_label(count)

	if _custom_count_note_lbl != null:
		if count == 0:
			_custom_count_note_lbl.text = "No custom communities queued. Click '+ Add Community' to add communities for the next epoch."
		else:
			_custom_count_note_lbl.text = (
				"%d queued for NEXT epoch (does not alter live epoch). " % count
				+ "Top/oldest (#1, #2, ...) randomly replace generated communities up to the map's spawned community count."
			)

	if config == null or count == 0:
		return

	for idx in range(count):
		var spec: CustomCommunitySpec = config.custom_communities[idx]
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UiThemeHelper.make_panel_style(UiThemeHelper.BG_CARD, UiThemeHelper.BORDER_STONE, 5, 6))
		_custom_list_vbox.add_child(card)

		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 4)
		card.add_child(cv)

		# Header row: Priority #idx+1, Color swatch, Name LineEdit, Dup, Del
		var hdr := HBoxContainer.new()
		hdr.add_theme_constant_override("separation", 5)
		cv.add_child(hdr)

		var rank_lbl := Label.new()
		rank_lbl.text = "#%d" % (idx + 1)
		rank_lbl.tooltip_text = "Priority #%d (oldest replace generated communities first)" % (idx + 1)
		rank_lbl.add_theme_font_size_override("font_size", 12)
		rank_lbl.add_theme_color_override("font_color", UiThemeHelper.ACCENT_OCHRE)
		hdr.add_child(rank_lbl)

		var col_btn := ColorPickerButton.new()
		col_btn.focus_mode = Control.FOCUS_NONE
		col_btn.edit_alpha = false
		col_btn.color = spec.color
		col_btn.custom_minimum_size = Vector2(24.0, 24.0)
		col_btn.tooltip_text = "Customize community territory color"
		var captured_spec: CustomCommunitySpec = spec
		col_btn.color_changed.connect(func(c: Color) -> void:
			captured_spec.color = c
		)
		hdr.add_child(col_btn)

		var name_edit := LineEdit.new()
		name_edit.text = spec.community_name
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_edit.add_theme_font_size_override("font_size", 12)
		name_edit.add_theme_constant_override("minimum_character_width", 6)
		name_edit.text_changed.connect(func(new_txt: String) -> void:
			var cleaned: String = new_txt.strip_edges()
			if not cleaned.is_empty():
				captured_spec.community_name = cleaned
		)
		name_edit.text_submitted.connect(func(_t: String) -> void:
			name_edit.release_focus()
		)
		hdr.add_child(name_edit)

		var dup_btn := Button.new()
		dup_btn.text = "Dup"
		dup_btn.add_theme_font_size_override("font_size", 11)
		dup_btn.tooltip_text = "Duplicate this custom community (exact traits, new random name & color)"
		UiThemeHelper.style_button(dup_btn, false, UiThemeHelper.ACCENT_OCHRE)
		var captured_uid: int = spec.uid
		dup_btn.pressed.connect(func() -> void:
			duplicate_custom_community(captured_uid)
		)
		hdr.add_child(dup_btn)

		var del_btn := Button.new()
		del_btn.text = "Del"
		del_btn.add_theme_font_size_override("font_size", 11)
		del_btn.tooltip_text = "Remove this custom community from next epoch settings"
		UiThemeHelper.style_button(del_btn, false, UiThemeHelper.ACCENT_PAUSED)
		del_btn.pressed.connect(func() -> void:
			if config != null:
				config.remove_custom_community_by_uid(captured_uid)
				_rebuild_custom_communities_ui()
				custom_communities_changed.emit(config.custom_communities.size())
		)
		hdr.add_child(del_btn)

		# 3-column compact grid for all 9 traits (derived from SimConfig metadata, all step 0.05)
		var grid := GridContainer.new()
		grid.columns = 3
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_theme_constant_override("h_separation", 5)
		grid.add_theme_constant_override("v_separation", 3)
		cv.add_child(grid)

		for t_key in SimConfig.TRAIT_KEYS:
			var t_meta: Dictionary = config.trait_distributions[t_key]
			var capped_right: bool = bool(t_meta.get("capped_right", false))
			var tip_str: String = "%s\n%s" % [String(t_meta["label"]), String(t_meta.get("tooltip", ""))]

			var cell := VBoxContainer.new()
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.add_theme_constant_override("separation", 1)
			grid.add_child(cell)

			var cap := Label.new()
			cap.text = String(t_meta["short"])
			cap.tooltip_text = tip_str
			cap.mouse_filter = Control.MOUSE_FILTER_STOP
			cap.add_theme_font_size_override("font_size", 10)
			cap.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
			cell.add_child(cap)

			var sb := SafeSpinBox.new()
			sb.min_value = 0.0
			sb.max_value = 1.0 if capped_right else 1000.0
			sb.allow_greater = not capped_right
			sb.step = SimConfig.TRAIT_STEP
			sb.tooltip_text = tip_str
			sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sb.get_line_edit().add_theme_constant_override("minimum_character_width", 3)
			sb.set_value_no_signal(float(spec.get(t_key)))
			var captured_key: String = t_key
			sb.value_changed.connect(func(v: float) -> void:
				captured_spec.set(captured_key, config.clamp_trait_value(captured_key, v))
			)
			var le: LineEdit = sb.get_line_edit()
			le.text_submitted.connect(func(_txt: String) -> void:
				le.release_focus()
			)
			cell.add_child(sb)


func _add_int_param_row(parent: VBoxContainer, title: String, prop_name: String, min_v: int, max_v: int, tip_text: String = "") -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)

	var lbl := Label.new()
	lbl.text = title
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_PRIMARY if not tip_text.is_empty() else UiThemeHelper.TEXT_MUTED)
	if not tip_text.is_empty():
		lbl.tooltip_text = tip_text
		lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(lbl)

	var sb := SafeSpinBox.new()
	sb.min_value = float(min_v)
	sb.max_value = float(max_v)
	sb.step = 1.0
	if not tip_text.is_empty():
		sb.tooltip_text = tip_text
	sb.custom_minimum_size = Vector2(88.0, 24.0)
	sb.get_line_edit().add_theme_constant_override("minimum_character_width", 4)
	sb.value_changed.connect(func(v: float) -> void:
		var iv: int = clampi(int(round(v)), min_v, max_v)
		if config != null:
			config.set(prop_name, iv)
		if prop_name == "peaceful_end_turns":
			peaceful_end_turns_changed.emit(iv)
	)
	sb.get_line_edit().text_submitted.connect(func(_txt: String) -> void:
		sb.get_line_edit().release_focus()
	)
	row.add_child(sb)
	_spin_refs[prop_name] = sb


func _add_param_row(parent: VBoxContainer, title: String, prop_name: String, min_v: float, max_v: float, step_v: float, tip_text: String = "") -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)

	var lbl := Label.new()
	lbl.text = title
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", UiThemeHelper.TEXT_MUTED)
	if not tip_text.is_empty():
		lbl.tooltip_text = tip_text
		lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(lbl)

	var sb := SafeSpinBox.new()
	sb.min_value = min_v
	sb.max_value = max_v
	sb.step = step_v
	if not tip_text.is_empty():
		sb.tooltip_text = tip_text
	sb.custom_minimum_size = Vector2(88.0, 24.0)
	sb.get_line_edit().add_theme_constant_override("minimum_character_width", 4)
	sb.value_changed.connect(func(v: float) -> void:
		if config != null:
			config.set(prop_name, v)
	)
	sb.get_line_edit().text_submitted.connect(func(_txt: String) -> void:
		sb.get_line_edit().release_focus()
	)
	row.add_child(sb)
	_spin_refs[prop_name] = sb


func _add_trait_mean_spin(parent: HBoxContainer, t_key: String, capped_right: bool, tip_text: String) -> void:
	var sb := SafeSpinBox.new()
	sb.min_value = 0.0
	sb.max_value = 1.0 if capped_right else 1000.0
	sb.allow_greater = not capped_right
	sb.step = SimConfig.TRAIT_STEP
	sb.tooltip_text = tip_text
	sb.custom_minimum_size = Vector2(74.0, 24.0)
	sb.get_line_edit().add_theme_constant_override("minimum_character_width", 3)
	sb.value_changed.connect(func(v: float) -> void:
		if config != null and config.trait_distributions.has(t_key):
			var d: Dictionary = config.trait_distributions[t_key]
			d["mean"] = config.clamp_trait_value(t_key, v)
	)
	var le: LineEdit = sb.get_line_edit()
	le.text_submitted.connect(func(_txt: String) -> void:
		le.release_focus()
	)
	parent.add_child(sb)
	_spin_refs["%s.mean" % t_key] = sb


func _sync_controls_from_config() -> void:
	if config == null or _spin_refs.is_empty():
		return
	var world_props: Array[String] = [
		"world_seed",
		"hex_count",
		"requested_community_count",
		"peaceful_end_turns",
		"initial_wealth",
		"water_ratio",
		"mountain_ratio",
		"k_econ",
		"spite_raid_threshold",
		"max_spite_loss_ratio",
	]
	for prop in world_props:
		if _spin_refs.has(prop):
			var sb: SpinBox = _spin_refs[prop]
			sb.set_value_no_signal(float(config.get(prop)))
	for t_key in SimConfig.TRAIT_KEYS:
		var d: Dictionary = config.trait_distributions[t_key]
		var ref_key: String = "%s.mean" % t_key
		if _spin_refs.has(ref_key):
			var sb: SpinBox = _spin_refs[ref_key]
			sb.set_value_no_signal(float(d["mean"]))
		if _uniform_checks.has(t_key):
			var chk: CheckBox = _uniform_checks[t_key]
			chk.set_pressed_no_signal(bool(d.get("uniform", false)))


func _on_reset_defaults() -> void:
	if config == null:
		return
	UiThemeHelper.commit_active_focus(self)
	var saved_seed: int = config.world_seed
	var saved_hexes: int = config.hex_count
	var saved_communities: int = config.requested_community_count
	var saved_custom: Array = config.custom_communities.duplicate()
	var saved_uid: int = config._next_custom_uid
	config.reset_defaults()
	config.world_seed = saved_seed
	config.hex_count = saved_hexes
	config.requested_community_count = saved_communities
	config.custom_communities = saved_custom
	config._next_custom_uid = saved_uid
	_sync_controls_from_config()
	peaceful_end_turns_changed.emit(config.peaceful_end_turns)


func _run_live_determinism_check() -> void:
	if config == null:
		return
	UiThemeHelper.commit_active_focus(self)
	var sim_a := Simulation.new()
	var sim_b := Simulation.new()
	sim_a.initialize_world(config)
	sim_b.initialize_world(config)
	var mismatch_turn: int = -1
	for t in range(1, 61):
		sim_a.step_turn()
		sim_b.step_turn()
		if sim_a.compute_state_hash() != sim_b.compute_state_hash():
			mismatch_turn = t
			break
	if mismatch_turn == -1:
		_det_status_lbl.text = "PASS: 2 independent 60-turn runs matched bit-for-bit (hash %d)." % sim_a.compute_state_hash()
		_det_status_lbl.add_theme_color_override("font_color", Color(0.45, 0.88, 0.52, 1.0))
	else:
		_det_status_lbl.text = "FAIL: Mismatch detected on turn %d!" % mismatch_turn
		_det_status_lbl.add_theme_color_override("font_color", UiThemeHelper.ACCENT_PAUSED)


func _switch_tab(tab_idx: int) -> void:
	_active_tab = tab_idx
	if _is_collapsed:
		_is_collapsed = false
		_body_container.visible = true
		_collapse_btn.text = "-"
	_cfg_scroll.visible = (tab_idx == TabIndex.NEW_EPOCH)
	_log_tab_box.visible = (tab_idx == TabIndex.LOG)
	_epoch_box.visible = (tab_idx == TabIndex.EPOCH_LOG)
	UiThemeHelper.style_button(_tab_new_epoch_btn, tab_idx == TabIndex.NEW_EPOCH)
	UiThemeHelper.style_button(_tab_log_btn, tab_idx == TabIndex.LOG)
	UiThemeHelper.style_button(_tab_epoch_log_btn, tab_idx == TabIndex.EPOCH_LOG)
	if tab_idx == TabIndex.LOG and _pending_log_scroll_to_end:
		_schedule_scroll_log_to_end()


func _toggle_collapse() -> void:
	_is_collapsed = not _is_collapsed
	_body_container.visible = not _is_collapsed
	_collapse_btn.text = "+" if _is_collapsed else "-"
	custom_minimum_size.y = 0.0 if _is_collapsed else 300.0
