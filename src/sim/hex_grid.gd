class_name HexGrid
extends RefCounted

## Pointy-top odd-r hexagonal grid supporting any exact hex count from 1 up to 864.
## Direction indices (clockwise from top-left): 0=NW, 1=NE, 2=E, 3=SE, 4=SW, 5=W.

const EVEN_ROW_OFFSETS: Array = [
	Vector2i(-1, -1), # 0: NW
	Vector2i(0, -1),  # 1: NE
	Vector2i(1, 0),   # 2: E
	Vector2i(0, 1),   # 3: SE
	Vector2i(-1, 1),  # 4: SW
	Vector2i(-1, 0),  # 5: W
]

const ODD_ROW_OFFSETS: Array = [
	Vector2i(0, -1),  # 0: NW
	Vector2i(1, -1),  # 1: NE
	Vector2i(1, 0),   # 2: E
	Vector2i(1, 1),   # 3: SE
	Vector2i(0, 1),   # 4: SW
	Vector2i(-1, 0),  # 5: W
]

var cols: int = 0
var rows: int = 0
var total_hexes: int = 0
var tiles: Array[HexTileData] = []

var _coord_to_id: PackedInt32Array = PackedInt32Array()
# Flat table of size total_hexes * 6 storing neighbor tile_id or -1 for each direction 0..5.
var _dir_neighbors: PackedInt32Array = PackedInt32Array()
var _valid_neighbors: Array = [] # Array of PackedInt32Array per tile_id


func build_grid(target_hex_count: int) -> void:
	total_hexes = clampi(target_hex_count, 1, SimConfig.MAX_HEX_COUNT)
	# ~3:2 aspect ratio; 864 yields exact 36 x 24 = 864.
	cols = maxi(1, int(ceil(sqrt(float(total_hexes) * 1.5))))
	rows = maxi(1, int(ceil(float(total_hexes) / float(cols))))

	_coord_to_id.resize(cols * rows)
	_coord_to_id.fill(-1)
	tiles.clear()

	var remaining: int = total_hexes
	var next_id: int = 0
	for r in range(rows):
		if remaining <= 0:
			break
		var count_in_row: int = mini(cols, remaining)
		var start_col: int = (cols - count_in_row) / 2
		for i in range(count_in_row):
			var c: int = start_col + i
			var tile := HexTileData.new(next_id, c, r)
			tiles.append(tile)
			_coord_to_id[r * cols + c] = next_id
			next_id += 1
		remaining -= count_in_row

	_precompute_neighbors()


func _precompute_neighbors() -> void:
	_dir_neighbors.resize(total_hexes * 6)
	_dir_neighbors.fill(-1)
	_valid_neighbors.clear()
	_valid_neighbors.resize(total_hexes)

	for tile in tiles:
		var offsets: Array = ODD_ROW_OFFSETS if (tile.row & 1) == 1 else EVEN_ROW_OFFSETS
		var list := PackedInt32Array()
		for dir_idx in range(6):
			var off: Vector2i = offsets[dir_idx]
			var nc: int = tile.col + off.x
			var nr: int = tile.row + off.y
			var nid: int = get_tile_id_at(nc, nr)
			_dir_neighbors[tile.id * 6 + dir_idx] = nid
			if nid != -1:
				list.append(nid)
		_valid_neighbors[tile.id] = list


func get_tile_id_at(col: int, row: int) -> int:
	if col < 0 or col >= cols or row < 0 or row >= rows:
		return -1
	return _coord_to_id[row * cols + col]


func get_neighbor_in_dir(tile_id: int, dir_idx: int) -> int:
	return _dir_neighbors[tile_id * 6 + dir_idx]


func get_neighbors(tile_id: int) -> PackedInt32Array:
	return _valid_neighbors[tile_id]


static func offset_to_axial(col: int, row: int) -> Vector2i:
	@warning_ignore("integer_division")
	var q: int = col - ((row - (row & 1)) / 2)
	return Vector2i(q, row)


static func hex_distance_coords(col_a: int, row_a: int, col_b: int, row_b: int) -> int:
	var a: Vector2i = offset_to_axial(col_a, row_a)
	var b: Vector2i = offset_to_axial(col_b, row_b)
	var dq: int = a.x - b.x
	var dr: int = a.y - b.y
	var ds: int = (-a.x - a.y) - (-b.x - b.y)
	@warning_ignore("integer_division")
	return (absi(dq) + absi(dr) + absi(ds)) / 2


func hex_distance(tile_a_id: int, tile_b_id: int) -> int:
	var ta: HexTileData = tiles[tile_a_id]
	var tb: HexTileData = tiles[tile_b_id]
	return hex_distance_coords(ta.col, ta.row, tb.col, tb.row)


func compute_passable_components() -> Array:
	## Returns an Array of Array[int] connected passable GROUND components, sorted largest-first.
	var visited := PackedByteArray()
	visited.resize(total_hexes)
	visited.fill(0)
	var components: Array = []

	for tile in tiles:
		if not tile.is_passable() or visited[tile.id] != 0:
			continue
		var comp: Array[int] = []
		var queue: Array[int] = [tile.id]
		visited[tile.id] = 1
		var head: int = 0
		while head < queue.size():
			var curr: int = queue[head]
			head += 1
			comp.append(curr)
			var nbrs: PackedInt32Array = _valid_neighbors[curr]
			for nid in nbrs:
				if visited[nid] == 0 and tiles[nid].is_passable():
					visited[nid] = 1
					queue.append(nid)
		components.append(comp)

	# Deterministic insertion/merge sort by descending component size, tie-broken by lowest first tile_id.
	components.sort_custom(func(a: Array, b: Array) -> bool:
		if a.size() != b.size():
			return a.size() > b.size()
		return int(a[0]) < int(b[0])
	)
	return components
