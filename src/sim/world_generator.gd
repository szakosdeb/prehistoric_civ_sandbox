class_name WorldGenerator
extends RefCounted

## Seeded prehistoric map and hunter-gatherer community generator.

const COMMUNITY_PREFIXES: Array[String] = [
	"Ochre", "Flint", "Mammoth", "Red", "Ash", "River", "Basalt", "Dawn",
	"Amber", "Bison", "Bone", "Cedar", "Chalk", "Ember", "Frost", "Granite",
	"Hearth", "Horn", "Ivory", "Juniper", "Marsh", "Mist", "Moss", "Obsidian",
	"Pine", "Raven", "Reed", "Ridge", "Silt", "Slate", "Smoke", "Stone",
	"Sun", "Thorn", "Timber", "Tundra", "Valley", "Willow", "Wolf", "Aurochs",
]

const COMMUNITY_SUFFIXES: Array[String] = [
	"Clan", "Walkers", "Kin", "Antler", "Hollow", "Spear", "Fang", "Hearth",
	"Circle", "Runners", "Trackers", "Watchers", "Foragers", "folk", "Tribe", "Hunters",
]


class GenerationResult extends RefCounted:
	var grid: HexGrid = null
	var communities: Array[CommunityData] = []
	var passable_tile_count: int = 0
	var spawned_community_count: int = 0
	var discarded_community_count: int = 0


static func generate(config: SimConfig, rng: SimRng) -> GenerationResult:
	config.sanitize()
	var result := GenerationResult.new()
	var grid := HexGrid.new()
	grid.build_grid(config.hex_count)
	result.grid = grid

	_generate_terrain_and_resources(grid, config, rng)

	# Collect passable tiles grouped by largest connected regions first.
	var components: Array = grid.compute_passable_components()
	var passable_ordered: Array[int] = []
	for comp in components:
		for tid in comp:
			passable_ordered.append(int(tid))

	result.passable_tile_count = passable_ordered.size()
	var target_communities: int = mini(config.requested_community_count, result.passable_tile_count)
	result.spawned_community_count = maxi(0, target_communities)
	result.discarded_community_count = maxi(0, config.requested_community_count - result.spawned_community_count)

	if result.spawned_community_count > 0:
		var spawn_tiles: Array[int] = _pick_spaced_spawn_tiles(grid, components, result.spawned_community_count, rng)
		result.communities = _create_communities(grid, spawn_tiles, config, rng)

	return result


static func _generate_terrain_and_resources(grid: HexGrid, config: SimConfig, rng: SimRng) -> void:
	var total: int = grid.total_hexes
	var elev_noise := SimNoise.new(rng.next_int_range(1, 100000000))
	var moist_noise := SimNoise.new(rng.next_int_range(1, 100000000))
	var fert_noise := SimNoise.new(rng.next_int_range(1, 100000000))

	var freq_scale: float = 1.0 / maxf(4.0, sqrt(float(total)) * 0.34)
	var elev_scores: Array[float] = []
	elev_scores.resize(total)
	var indices: Array[int] = []
	indices.resize(total)

	for tile in grid.tiles:
		var wx: float = (float(tile.col) + (0.5 if (tile.row & 1) == 1 else 0.0)) * freq_scale
		var wy: float = float(tile.row) * 0.8660254 * freq_scale
		var base_e: float = elev_noise.fbm(wx, wy, 4, 2.0, 0.5)
		var ridge_e: float = elev_noise.ridged(wx * 1.15 + 11.3, wy * 1.15 + 7.1, 3)
		var elev: float = base_e * 0.68 + ridge_e * 0.32
		elev_scores[tile.id] = elev
		indices[tile.id] = tile.id

	# Sort tile IDs by elevation ascending (tie-broken by tile ID) to match water/mountain ratios deterministically.
	indices.sort_custom(func(a: int, b: int) -> bool:
		if elev_scores[a] != elev_scores[b]:
			return elev_scores[a] < elev_scores[b]
		return a < b
	)

	var water_count: int = int(round(float(total) * config.water_ratio))
	var mountain_count: int = int(round(float(total) * config.mountain_ratio))
	# Guarantee at least 1 passable ground tile if total >= 1.
	if water_count + mountain_count >= total:
		if total == 1:
			water_count = 0
			mountain_count = 0
		else:
			while water_count + mountain_count >= total:
				if mountain_count > 0:
					mountain_count -= 1
				elif water_count > 0:
					water_count -= 1

	for rank in range(total):
		var tid: int = indices[rank]
		var tile: HexTileData = grid.tiles[tid]
		if rank < water_count:
			tile.terrain = HexTileData.TerrainType.WATER
			tile.resource = 0
		elif rank >= total - mountain_count:
			tile.terrain = HexTileData.TerrainType.MOUNTAIN
			tile.resource = 0
		else:
			tile.terrain = HexTileData.TerrainType.GROUND

	# Assign resource richness 1..5 to GROUND tiles based on moisture, fertility noise, and proximity to water.
	var fertility_records: Array = []
	for tile in grid.tiles:
		if not tile.is_passable():
			continue
		var wx: float = (float(tile.col) + (0.5 if (tile.row & 1) == 1 else 0.0)) * (freq_scale * 1.35)
		var wy: float = float(tile.row) * 0.8660254 * (freq_scale * 1.35)
		var moisture: float = moist_noise.fbm(wx + 31.7, wy + 19.4, 3, 2.0, 0.5)
		var game_abundance: float = fert_noise.fbm(wx + 73.2, wy + 53.9, 3, 2.1, 0.55)

		var touches_water: bool = false
		var touches_mountain: bool = false
		for nid in grid.get_neighbors(tile.id):
			var nt: int = grid.tiles[nid].terrain
			if nt == HexTileData.TerrainType.WATER:
				touches_water = true
			elif nt == HexTileData.TerrainType.MOUNTAIN:
				touches_mountain = true

		var score: float = moisture * 0.42 + game_abundance * 0.46 + rng.next_float() * 0.08
		if touches_water:
			score += 0.14 # Lush lakeside / river valley hunting grounds
		if touches_mountain:
			score -= 0.05 # Rocky foothills
		fertility_records.append([tile.id, score])

	# Rank fertility scores into prehistoric resource distribution:
	# ~28% res 1, ~30% res 2, ~22% res 3, ~13% res 4, ~7% res 5.
	fertility_records.sort_custom(func(a: Array, b: Array) -> bool:
		if float(a[1]) != float(b[1]):
			return float(a[1]) < float(b[1])
		return int(a[0]) < int(b[0])
	)

	var ground_total: int = fertility_records.size()
	for idx in range(ground_total):
		var tid: int = int(fertility_records[idx][0])
		var pct: float = (float(idx) + 0.5) / float(maxi(1, ground_total))
		var res_val: int = 1
		if pct >= 0.93:
			res_val = 5
		elif pct >= 0.80:
			res_val = 4
		elif pct >= 0.58:
			res_val = 3
		elif pct >= 0.28:
			res_val = 2
		else:
			res_val = 1
		grid.tiles[tid].resource = res_val


static func _pick_spaced_spawn_tiles(
	grid: HexGrid,
	components: Array,
	target_count: int,
	rng: SimRng
) -> Array[int]:
	# Build candidate pool preferring major landmasses first, expanding to smaller islands only if needed.
	var pool: Array[int] = []
	for comp in components:
		for tid in comp:
			pool.append(int(tid))
		if pool.size() >= maxi(target_count * 3, target_count):
			break

	if pool.size() < target_count:
		pool.clear()
		for comp in components:
			for tid in comp:
				pool.append(int(tid))

	var chosen: Array[int] = []
	var used := PackedByteArray()
	used.resize(grid.total_hexes)
	used.fill(0)

	# Pick first community randomly within the candidate pool.
	var first_idx: int = rng.next_int_range(0, pool.size() - 1)
	var first_tid: int = pool[first_idx]
	chosen.append(first_tid)
	used[first_tid] = 1

	var min_dist: PackedInt32Array = PackedInt32Array()
	min_dist.resize(pool.size())
	for i in range(pool.size()):
		min_dist[i] = grid.hex_distance(pool[i], first_tid)

	while chosen.size() < target_count:
		var best_pool_idx: int = -1
		var best_d: int = -1
		var best_jitter: float = -1.0

		for i in range(pool.size()):
			var cand_tid: int = pool[i]
			if used[cand_tid] != 0:
				continue
			var d: int = min_dist[i]
			var jitter: float = rng.next_float()
			if d > best_d or (d == best_d and jitter > best_jitter):
				best_d = d
				best_jitter = jitter
				best_pool_idx = i

		if best_pool_idx == -1:
			break

		var picked_tid: int = pool[best_pool_idx]
		chosen.append(picked_tid)
		used[picked_tid] = 1

		for i in range(pool.size()):
			var cand_tid: int = pool[i]
			if used[cand_tid] != 0:
				continue
			var d_new: int = grid.hex_distance(cand_tid, picked_tid)
			if d_new < min_dist[i]:
				min_dist[i] = d_new

	return chosen


static func _create_communities(
	grid: HexGrid,
	spawn_tiles: Array[int],
	config: SimConfig,
	rng: SimRng
) -> Array[CommunityData]:
	var communities_out: Array[CommunityData] = []
	var used_names: Dictionary = {}
	var replace_count: int = mini(config.custom_communities.size(), spawn_tiles.size())
	# Reserve active custom community names first so generated communities never collide with them.
	for custom_i in range(replace_count):
		var c_spec: CustomCommunitySpec = config.custom_communities[custom_i]
		used_names[c_spec.community_name] = true
	var hue_offset: float = rng.next_float()

	for i in range(spawn_tiles.size()):
		var c_name: String = generate_unique_community_name(i, used_names, rng)
		var c_color: Color = generate_community_color(i, hue_offset)
		var comm := CommunityData.new(i, c_name, c_color)

		comm.wealth = CommunityData.snap_value(config.initial_wealth)
		for t_key in SimConfig.TRAIT_KEYS:
			comm.set(t_key, config.sample_trait(t_key, rng))

		var start_tid: int = spawn_tiles[i]
		grid.tiles[start_tid].owner_id = i
		comm.owned_tile_ids.append(start_tid)

		comm.wealth_growth = CommunityData.snap_value(float(grid.tiles[start_tid].resource) * comm.productivity)
		comm.strength = CommunityData.snap_value(comm.wealth * (comm.militarism * 0.01))
		comm.snapshot_wealth = comm.wealth
		comm.snapshot_strength = comm.strength
		comm.last_action_type = "SPAWN"
		comm.last_decision_trace = "Settled hex (%d, %d) with resource %d." % [
			grid.tiles[start_tid].col,
			grid.tiles[start_tid].row,
			grid.tiles[start_tid].resource,
		]
		communities_out.append(comm)

	# Randomly replace generated communities with predetermined custom communities (from oldest/top first).
	if replace_count > 0:
		var slot_indices: Array[int] = []
		slot_indices.resize(communities_out.size())
		for s_idx in range(communities_out.size()):
			slot_indices[s_idx] = s_idx
		# Partial Fisher-Yates shuffle to select replace_count distinct random generated community slots
		for pick_i in range(replace_count):
			var swap_j: int = rng.next_int_range(pick_i, communities_out.size() - 1)
			var tmp_slot: int = slot_indices[pick_i]
			slot_indices[pick_i] = slot_indices[swap_j]
			slot_indices[swap_j] = tmp_slot

		for custom_i in range(replace_count):
			var target_slot: int = slot_indices[custom_i]
			var spec: CustomCommunitySpec = config.custom_communities[custom_i]
			var target_comm: CommunityData = communities_out[target_slot]
			var start_tid: int = target_comm.owned_tile_ids[0]

			target_comm.is_custom = true
			target_comm.custom_uid = spec.uid
			target_comm.community_name = spec.community_name
			target_comm.color = spec.color
			for t_key in SimConfig.TRAIT_KEYS:
				target_comm.set(t_key, config.clamp_trait_value(t_key, float(spec.get(t_key))))

			target_comm.wealth_growth = CommunityData.snap_value(float(grid.tiles[start_tid].resource) * target_comm.productivity)
			target_comm.strength = CommunityData.snap_value(target_comm.wealth * (target_comm.militarism * 0.01))
			target_comm.snapshot_wealth = target_comm.wealth
			target_comm.snapshot_strength = target_comm.strength
			target_comm.last_decision_trace = "Custom community settled hex (%d, %d) with resource %d." % [
				grid.tiles[start_tid].col,
				grid.tiles[start_tid].row,
				grid.tiles[start_tid].resource,
			]

	return communities_out


static func generate_unique_community_name(idx: int, used_names: Dictionary, rng: SimRng) -> String:
	for _try in range(24):
		var pref: String = COMMUNITY_PREFIXES[rng.next_int_range(0, COMMUNITY_PREFIXES.size() - 1)]
		var suff: String = COMMUNITY_SUFFIXES[rng.next_int_range(0, COMMUNITY_SUFFIXES.size() - 1)]
		var candidate: String = "%s %s" % [pref, suff] if suff != "folk" else "%sfolk" % pref
		if not used_names.has(candidate):
			used_names[candidate] = true
			return candidate
	var fallback: String = "Community #%d" % (idx + 1)
	used_names[fallback] = true
	return fallback


static func generate_community_color(idx: int, hue_offset: float) -> Color:
	# Golden-ratio hue stepping with warm prehistoric pigment saturation & brightness levels.
	var golden_conj: float = 0.61803398875
	var hue: float = fmod(hue_offset + float(idx) * golden_conj, 1.0)
	var sat_tier: int = idx % 3
	var sat: float = 0.62 if sat_tier == 0 else (0.74 if sat_tier == 1 else 0.52)
	var val_tier: int = (idx / 3) % 2
	var val: float = 0.86 if val_tier == 0 else 0.72
	return Color.from_hsv(hue, sat, val, 1.0)
