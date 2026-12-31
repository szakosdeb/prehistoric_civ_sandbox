extends Node2D

## Root scene controller wiring Simulation, HexMapView, MapCamera, and SandboxHud.

const MAX_TURNS_PER_FRAME_CAP: int = 600

var config: SimConfig = null
var simulation: Simulation = null

var hex_map_view: HexMapView = null
var map_camera: MapCamera = null
var hud: SandboxHud = null


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.09, 0.09, 0.08, 1.0))

	config = SimConfig.new()
	simulation = Simulation.new()

	hex_map_view = HexMapView.new()
	add_child(hex_map_view)

	map_camera = MapCamera.new()
	add_child(map_camera)
	map_camera.make_current()

	hud = SandboxHud.new()
	add_child(hud)

	hex_map_view.tile_hovered.connect(_on_tile_hovered)
	hex_map_view.tile_clicked.connect(_on_tile_clicked)

	hud.turn_step_requested.connect(_on_turn_step_requested)
	hud.turn_back_requested.connect(_on_turn_back_requested)
	hud.batch_turns_requested.connect(_on_batch_turns_requested)
	hud.max_speed_active_changed.connect(_on_max_speed_active_changed)
	hud.end_iteration_all_win_requested.connect(_on_end_iteration_all_win_requested)
	hud.abandon_iteration_requested.connect(_on_abandon_iteration_requested)
	hud.regenerate_world_requested.connect(_on_regenerate_world_requested)
	hud.community_selected.connect(_on_community_selected)

	_start_new_world()


func _start_new_world() -> void:
	simulation.start_new_epoch(config)
	hex_map_view.bind_simulation(simulation)
	hud.bind_state(simulation, config)
	hex_map_view.visible = not hud.turn_timer.is_max_speed_running()
	hex_map_view.set_selected_community(hud.selected_community_id)
	map_camera.frame_world_bounds(
		hex_map_view.get_world_bounds(),
		get_viewport_rect().size,
		344.0,
		404.0
	)


func _on_turn_step_requested() -> void:
	var rep: SimEvents.TurnReport = simulation.step_turn()
	if rep.iteration_ended:
		hex_map_view.bind_simulation(simulation)
		var next_sel: int = 0 if not simulation.communities.is_empty() else -1
		hud.on_new_iteration_started(next_sel)
		hex_map_view.set_selected_community(hud.selected_community_id)
	else:
		hex_map_view.queue_redraw()
		hud.refresh_all()


func _on_turn_back_requested() -> void:
	var iteration_before: int = simulation.current_iteration
	if not simulation.step_back():
		return
	var iteration_changed: bool = simulation.current_iteration != iteration_before
	if iteration_changed:
		hex_map_view.bind_simulation(simulation)
	else:
		hex_map_view.queue_redraw()
	hud.on_turn_stepped_back(iteration_changed)
	hex_map_view.set_selected_community(hud.selected_community_id)


func _on_batch_turns_requested(budget_usec: int) -> void:
	## Runs turns within a safe per-frame time budget while the map is hidden (zero flicker).
	var start_usec: int = Time.get_ticks_usec()
	var turns_done: int = 0
	var rolled_over: bool = false

	while turns_done < MAX_TURNS_PER_FRAME_CAP:
		var rep: SimEvents.TurnReport = simulation.step_turn()
		turns_done += 1
		if rep.iteration_ended:
			rolled_over = true
		if (Time.get_ticks_usec() - start_usec) >= budget_usec:
			break

	var elapsed_sec: float = maxf(0.0001, float(Time.get_ticks_usec() - start_usec) / 1000000.0)
	var wall_frame_sec: float = maxf(get_process_delta_time(), elapsed_sec)
	hud.turn_timer.report_batch_turns_completed(turns_done, wall_frame_sec)
	hud.refresh_after_fast_batch(wall_frame_sec, rolled_over)


func _on_max_speed_active_changed(is_active: bool) -> void:
	hex_map_view.visible = not is_active
	if not is_active:
		# Reveal and sync current map state immediately upon pausing or switching down to Speed 1-4
		hex_map_view.bind_simulation(simulation)
		hex_map_view.set_selected_community(hud.selected_community_id)


func _on_end_iteration_all_win_requested() -> void:
	simulation.end_current_iteration_all_win()
	hex_map_view.bind_simulation(simulation)
	var next_sel: int = 0 if not simulation.communities.is_empty() else -1
	hud.on_new_iteration_started(next_sel)
	hex_map_view.set_selected_community(hud.selected_community_id)


func _on_abandon_iteration_requested() -> void:
	simulation.abandon_current_iteration()
	hex_map_view.bind_simulation(simulation)
	var next_sel: int = 0 if not simulation.communities.is_empty() else -1
	hud.on_new_iteration_started(next_sel)
	hex_map_view.set_selected_community(hud.selected_community_id)


func _on_regenerate_world_requested() -> void:
	_start_new_world()


func _on_community_selected(community_id: int) -> void:
	hex_map_view.set_selected_community(community_id)


func _on_tile_hovered(tile_id: int) -> void:
	hud.set_hovered_tile(tile_id)


func _on_tile_clicked(tile_id: int) -> void:
	if not hex_map_view.visible or tile_id < 0 or tile_id >= simulation.grid.total_hexes:
		return
	var owner_id: int = simulation.grid.tiles[tile_id].owner_id
	if owner_id != -1:
		hud.select_community(owner_id)
