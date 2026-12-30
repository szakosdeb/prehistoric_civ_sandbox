class_name HexMapView
extends Node2D

## Minimalist prehistoric hex map renderer.
## Colors tiles by Ground/Water/Mountain, shades owned Ground hexes in community colors,
## draws distinct owner territory borders, and colors resource numbers 1..5 (White/Yellow/Orange/Pink/Red).

signal tile_hovered(tile_id: int)
signal tile_clicked(tile_id: int)

const HEX_RADIUS: float = 26.0
const SQRT3: float = 1.7320508075688772
const HEX_WIDTH: float = SQRT3 * HEX_RADIUS
const HEX_VERT_STEP: float = 1.5 * HEX_RADIUS

# Minimalist prehistoric terrain palette
const COLOR_GROUND: Color = Color(0.37, 0.33, 0.25, 1.0)
const COLOR_WATER: Color = Color(0.15, 0.28, 0.35, 1.0)
const COLOR_MOUNTAIN: Color = Color(0.20, 0.19, 0.18, 1.0)
const COLOR_GRID_LINE: Color = Color(0.11, 0.10, 0.09, 0.65)
const COLOR_HOVER_RING: Color = Color(0.95, 0.91, 0.78, 0.90)
const COLOR_SELECTED_COMMUNITY_GLOW: Color = Color(1.0, 0.97, 0.86, 0.95)
const COLOR_TEXT_OUTLINE: Color = Color(0.05, 0.05, 0.05, 0.94)

# Resource height colors requested: 1=white, 2=yellow, 3=orange, 4=pink, 5=red
const RESOURCE_COLORS: Array[Color] = [
	Color(0.75, 0.75, 0.75, 1.0), # 0 (unused on ground)
	Color(0.97, 0.97, 0.97, 1.0), # 1 = White
	Color(1.00, 0.91, 0.22, 1.0), # 2 = Yellow
	Color(1.00, 0.56, 0.12, 1.0), # 3 = Orange
	Color(1.00, 0.46, 0.74, 1.0), # 4 = Pink
	Color(0.95, 0.18, 0.18, 1.0), # 5 = Red
]

var simulation: Simulation = null
var hovered_tile_id: int = -1
var selected_community_id: int = -1

var _unit_verts: PackedVector2Array = PackedVector2Array()
var _tile_centers: PackedVector2Array = PackedVector2Array()


func _ready() -> void:
	_build_unit_hex()


func _build_unit_hex() -> void:
	var hw: float = 0.5 * HEX_WIDTH
	var hr: float = 0.5 * HEX_RADIUS
	_unit_verts = PackedVector2Array([
		Vector2(0.0, -HEX_RADIUS), # V0: top apex
		Vector2(hw, -hr),          # V1: upper-right
		Vector2(hw, hr),           # V2: lower-right
		Vector2(0.0, HEX_RADIUS),  # V3: bottom apex
		Vector2(-hw, hr),          # V4: lower-left
		Vector2(-hw, -hr),         # V5: upper-left
	])


func bind_simulation(sim: Simulation) -> void:
	simulation = sim
	hovered_tile_id = -1
	_rebuild_centers()
	queue_redraw()


func set_selected_community(community_id: int) -> void:
	if selected_community_id != community_id:
		selected_community_id = community_id
		queue_redraw()


func _rebuild_centers() -> void:
	_tile_centers.clear()
	if simulation == null or simulation.grid == null:
		return
	var total: int = simulation.grid.total_hexes
	_tile_centers.resize(total)
	for tile in simulation.grid.tiles:
		_tile_centers[tile.id] = tile_coord_to_world(tile.col, tile.row)


static func tile_coord_to_world(col: int, row: int) -> Vector2:
	var shift: float = 0.5 if (row & 1) == 1 else 0.0
	var cx: float = (float(col) + shift) * HEX_WIDTH
	var cy: float = float(row) * HEX_VERT_STEP
	return Vector2(cx, cy)


func get_world_bounds() -> Rect2:
	if _tile_centers.is_empty():
		return Rect2(-100.0, -100.0, 200.0, 200.0)
	var min_x: float = INF
	var min_y: float = INF
	var max_x: float = -INF
	var max_y: float = -INF
	for c in _tile_centers:
		min_x = minf(min_x, c.x - HEX_RADIUS)
		min_y = minf(min_y, c.y - HEX_RADIUS)
		max_x = maxf(max_x, c.x + HEX_RADIUS)
		max_y = maxf(max_y, c.y + HEX_RADIUS)
	return Rect2(Vector2(min_x, min_y), Vector2(max_x - min_x, max_y - min_y))


func _unhandled_input(event: InputEvent) -> void:
	if simulation == null or simulation.grid == null:
		return
	if event is InputEventMouseMotion:
		var world_pos: Vector2 = get_local_mouse_position()
		var tid: int = world_to_tile_id(world_pos)
		if tid != hovered_tile_id:
			hovered_tile_id = tid
			tile_hovered.emit(hovered_tile_id)
			queue_redraw()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			var tid: int = world_to_tile_id(get_local_mouse_position())
			tile_clicked.emit(tid)


func world_to_tile_id(pos: Vector2) -> int:
	if simulation == null or simulation.grid == null:
		return -1
	var fr: float = pos.y / HEX_VERT_STEP
	var fq: float = (pos.x / HEX_WIDTH) - 0.5 * fr
	var fs: float = -fq - fr

	var rq: int = roundi(fq)
	var rr: int = roundi(fr)
	var rs: int = roundi(fs)

	var dq: float = absf(float(rq) - fq)
	var dr: float = absf(float(rr) - fr)
	var ds: float = absf(float(rs) - fs)

	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs

	var row: int = rr
	var col: int = rq + ((row - (row & 1)) >> 1)
	return simulation.grid.get_tile_id_at(col, row)


func _draw() -> void:
	if simulation == null or simulation.grid == null:
		return
	if _tile_centers.size() != simulation.grid.total_hexes:
		_rebuild_centers()

	var grid: HexGrid = simulation.grid
	var comms: Array[CommunityData] = simulation.communities
	var font: Font = ThemeDB.fallback_font
	var font_size: int = 14
	var text_y_offset: float = (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5

	var poly := PackedVector2Array()
	poly.resize(6)
	var outline := PackedVector2Array()
	outline.resize(7)

	# Pass 1: Hex fills, subtle terrain marks, and fine hex grid lines
	for tile in grid.tiles:
		var center: Vector2 = _tile_centers[tile.id]
		for i in range(6):
			var p: Vector2 = center + _unit_verts[i]
			poly[i] = p
			outline[i] = p
		outline[6] = poly[0]

		var fill_color: Color = COLOR_GROUND
		if tile.terrain == HexTileData.TerrainType.WATER:
			fill_color = COLOR_WATER
		elif tile.terrain == HexTileData.TerrainType.MOUNTAIN:
			fill_color = COLOR_MOUNTAIN
		elif tile.owner_id != -1 and tile.owner_id < comms.size():
			var c_col: Color = comms[tile.owner_id].color
			var shade_mix: float = 0.68 if tile.owner_id == selected_community_id else 0.54
			fill_color = COLOR_GROUND.lerp(c_col, shade_mix)

		draw_colored_polygon(poly, fill_color)

		# Minimalist mountain peak chevron so dark mountains never blend ambiguously with dark UI
		if tile.terrain == HexTileData.TerrainType.MOUNTAIN:
			var peak_col := Color(0.34, 0.32, 0.30, 0.75)
			draw_line(center + Vector2(-8.0, 5.0), center + Vector2(0.0, -7.0), peak_col, 1.8)
			draw_line(center + Vector2(0.0, -7.0), center + Vector2(8.0, 5.0), peak_col, 1.8)

		draw_polyline(outline, COLOR_GRID_LINE, 1.1)

	# Pass 2: Distinct territory borders along outer edges of each community's owned tiles
	for tile in grid.tiles:
		if tile.owner_id == -1 or tile.owner_id >= comms.size():
			continue
		var center: Vector2 = _tile_centers[tile.id]
		var c_col: Color = comms[tile.owner_id].color
		var is_sel: bool = (tile.owner_id == selected_community_id)
		var border_col: Color = COLOR_SELECTED_COMMUNITY_GLOW if is_sel else c_col.lightened(0.28)
		var border_width: float = 3.8 if is_sel else 2.8

		for dir_idx in range(6):
			var nid: int = grid.get_neighbor_in_dir(tile.id, dir_idx)
			if nid == -1 or grid.tiles[nid].owner_id != tile.owner_id:
				var va: Vector2 = _unit_verts[(dir_idx + 5) % 6] * 0.92
				var vb: Vector2 = _unit_verts[dir_idx] * 0.92
				draw_line(center + va, center + vb, border_col, border_width)
				# Crisp dark outer seam on the shared hex boundary
				var ea: Vector2 = _unit_verts[(dir_idx + 5) % 6]
				var eb: Vector2 = _unit_verts[dir_idx]
				draw_line(center + ea, center + eb, Color(0.06, 0.06, 0.06, 0.90), 1.4)

	# Pass 3: Hovered hex highlight ring
	if hovered_tile_id >= 0 and hovered_tile_id < grid.total_hexes:
		var hc: Vector2 = _tile_centers[hovered_tile_id]
		for i in range(6):
			outline[i] = hc + _unit_verts[i] * 0.95
		outline[6] = outline[0]
		draw_polyline(outline, COLOR_HOVER_RING, 2.2)

	# Pass 4: Resource numbers (1..5) colored by height on passable GROUND tiles
	for tile in grid.tiles:
		if not tile.is_passable():
			continue
		var res: int = clampi(tile.resource, 1, 5)
		var res_col: Color = RESOURCE_COLORS[res]
		var res_str: String = str(res)
		var center: Vector2 = _tile_centers[tile.id]
		var box_pos := Vector2(center.x - 16.0, center.y + text_y_offset)
		draw_string_outline(
			font,
			box_pos,
			res_str,
			HORIZONTAL_ALIGNMENT_CENTER,
			32.0,
			font_size,
			4,
			COLOR_TEXT_OUTLINE
		)
		draw_string(
			font,
			box_pos,
			res_str,
			HORIZONTAL_ALIGNMENT_CENTER,
			32.0,
			font_size,
			res_col
		)
