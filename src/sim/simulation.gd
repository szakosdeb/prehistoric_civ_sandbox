class_name Simulation
extends RefCounted

## Deterministic 7-phase prehistoric community simulation engine.
## Pure RefCounted logic decoupled from Godot Node/Control presentation.

var config: SimConfig = null
var rng: SimRng = null
var grid: HexGrid = null
var communities: Array[CommunityData] = []
var current_turn: int = 0
var peaceful_turns: int = 0

# Epoch & Iteration tracking (reset on manual world regeneration)
var _epoch_base_config: SimConfig = null
var current_iteration: int = 1
var iteration_history: Array = [] # Array of SimEvents.IterationSummary
var epoch_total_winners: int = 0
var epoch_winner_trait_sums: Dictionary = {} # trait_key -> float
var epoch_custom_entries: Array = [] # Ordered [{ "uid": int, "name": String, "color": Color }] active in this epoch
var epoch_custom_win_counts: Dictionary = {} # custom_uid: int -> int wins

var passable_tile_count: int = 0
var spawned_community_count: int = 0
var discarded_community_count: int = 0

var last_turn_report: SimEvents.TurnReport = null
var recent_logs: Array[String] = []
var _current_iter_log_count: int = 0
const MAX_STORED_LOGS: int = 250
const MAX_STORED_LOG_TURNS: int = 40

# Collapsible intra-iteration log: [{ "iteration": int, "turn": int, "entries": Array[SimEvents.LogEntry] }]
var recent_log_turns: Array = []

# Step-back history (oldest -> newest), cleared on new epoch
const MAX_TURN_HISTORY: int = 200
var _turn_history: Array[TurnSnapshot] = []


class TurnSnapshot extends RefCounted:
	## Complete pre-turn state. Grid topology, terrain, and resources never change within an iteration,
	## so the grid is held by reference and only its mutable per-tile fields are copied.
	var config: SimConfig = null
	var grid: HexGrid = null
	var tile_owner_ids: PackedInt32Array = PackedInt32Array()
	var tile_event_summaries: Dictionary = {} # tile_id -> String (non-empty only)
	var communities: Array[CommunityData] = []
	var rng_state: int = 0
	var current_turn: int = 0
	var peaceful_turns: int = 0
	var current_iteration: int = 1
	var iteration_history_size: int = 0 # iteration_history is append-only within an epoch
	var epoch_total_winners: int = 0
	var epoch_winner_trait_sums: Dictionary = {}
	var epoch_custom_win_counts: Dictionary = {}
	var passable_tile_count: int = 0
	var spawned_community_count: int = 0
	var discarded_community_count: int = 0
	var last_turn_report: SimEvents.TurnReport = null
	var recent_logs: Array[String] = []
	var recent_log_turns: Array = []
	var current_iter_log_count: int = 0


static func derive_iteration_seed(base_seed: int, iteration_num: int) -> int:
	if iteration_num <= 1:
		return base_seed
	# Deterministic SplitMix64 mixing so each iteration in an epoch samples a fresh world from the same settings.
	var z: int = base_seed + (iteration_num - 1) * -7046029254386353131
	z = (z ^ SimRng._ushr(z, 30)) * -4658895280553007687
	z = (z ^ SimRng._ushr(z, 27)) * -7723592293110705685
	z = z ^ SimRng._ushr(z, 31)
	return z & 9223372036854775807


func initialize_world(sim_config: SimConfig) -> void:
	start_new_epoch(sim_config)


func start_new_epoch(sim_config: SimConfig) -> void:
	## Resets iteration counter and clears epoch history/averages, starting Iteration 1 of a new epoch.
	_epoch_base_config = sim_config.duplicate_config()
	_epoch_base_config.sanitize()
	current_iteration = 1
	iteration_history.clear()
	epoch_total_winners = 0
	epoch_winner_trait_sums.clear()
	for t_key in SimConfig.TRAIT_KEYS:
		epoch_winner_trait_sums[t_key] = 0.0
	epoch_custom_entries.clear()
	epoch_custom_win_counts.clear()
	recent_logs.clear()
	recent_log_turns.clear()
	_turn_history.clear()
	_start_iteration(1, true)
	var active_custom_n: int = mini(_epoch_base_config.custom_communities.size(), spawned_community_count)
	for ci in range(active_custom_n):
		var c_spec: CustomCommunitySpec = _epoch_base_config.custom_communities[ci]
		epoch_custom_entries.append({
			"uid": c_spec.uid,
			"name": c_spec.community_name,
			"color": c_spec.color,
		})
		epoch_custom_win_counts[c_spec.uid] = 0


func _start_iteration(iter_num: int, is_fresh_epoch: bool = false) -> void:
	current_iteration = iter_num
	config = _epoch_base_config.duplicate_config()
	config.world_seed = derive_iteration_seed(_epoch_base_config.world_seed, iter_num)
	config.sanitize()

	rng = SimRng.new(config.world_seed)
	current_turn = 0
	peaceful_turns = 0

	var gen: WorldGenerator.GenerationResult = WorldGenerator.generate(config, rng)
	grid = gen.grid
	communities = gen.communities
	passable_tile_count = gen.passable_tile_count
	spawned_community_count = gen.spawned_community_count
	discarded_community_count = gen.discarded_community_count

	last_turn_report = SimEvents.TurnReport.new()
	last_turn_report.turn_number = 0
	_current_iter_log_count = 0
	_begin_log_turn_group()
	var custom_active: int = mini(config.custom_communities.size(), spawned_community_count)
	var prefix: String = "[New Epoch | Iter 1]" if is_fresh_epoch else ("[Iter %d]" % current_iteration)
	var init_msg: String = "%s World generated (seed %d): %d hexes (%d passable), %d communities spawned" % [
		prefix,
		config.world_seed,
		grid.total_hexes,
		passable_tile_count,
		spawned_community_count,
	]
	if custom_active > 0:
		init_msg += " (%d custom)" % custom_active
	if discarded_community_count > 0:
		init_msg += " (%d surplus communities discarded)." % discarded_community_count
	else:
		init_msg += "."
	_log_entry(last_turn_report, "system", init_msg, "")


func set_peaceful_end_turns(turns: int) -> void:
	var clamped: int = maxi(1, turns)
	if config != null:
		config.peaceful_end_turns = clamped
	if _epoch_base_config != null:
		_epoch_base_config.peaceful_end_turns = clamped


func get_epoch_distribution_mean(trait_key: String) -> float:
	if _epoch_base_config != null and _epoch_base_config.trait_distributions.has(trait_key):
		return float(_epoch_base_config.trait_distributions[trait_key]["mean"])
	if config != null and config.trait_distributions.has(trait_key):
		return float(config.trait_distributions[trait_key]["mean"])
	return 0.0


func get_epoch_winner_trait_means() -> Dictionary:
	var means: Dictionary = {}
	for t_key in SimConfig.TRAIT_KEYS:
		if epoch_total_winners > 0:
			means[t_key] = float(epoch_winner_trait_sums.get(t_key, 0.0)) / float(epoch_total_winners)
		else:
			means[t_key] = 0.0
	return means


func get_epoch_custom_win_rates() -> Array:
	var total_iters: int = iteration_history.size()
	var out: Array = []
	for entry in epoch_custom_entries:
		var uid: int = int(entry["uid"])
		var wins: int = int(epoch_custom_win_counts.get(uid, 0))
		var pct: float = (float(wins) / float(total_iters)) * 100.0 if total_iters > 0 else 0.0
		out.append({
			"uid": uid,
			"name": String(entry["name"]),
			"color": entry["color"],
			"wins": wins,
			"total_iterations": total_iters,
			"win_pct": pct,
		})
	return out


func end_current_iteration_all_win() -> SimEvents.TurnReport:
	## Ends the current iteration immediately, counting every currently alive community as a winner,
	## and starts the next iteration in the epoch.
	_push_turn_snapshot()
	var report := SimEvents.TurnReport.new()
	report.turn_number = current_turn
	var survivors: Array[CommunityData] = []
	for comm in communities:
		if comm.alive:
			survivors.append(comm)
	var summary: SimEvents.IterationSummary = _record_iteration_completion(survivors, "Manual End (All Win)", report)
	report.iteration_ended = true
	report.iteration_summary = summary
	_start_iteration(current_iteration + 1, false)
	last_turn_report = report
	return report


func abandon_current_iteration() -> void:
	## Discards the current iteration from both iteration_history and recent_logs,
	## and starts the next iteration fresh under the current epoch settings.
	_push_turn_snapshot()
	var to_remove: int = mini(_current_iter_log_count, recent_logs.size())
	if to_remove > 0:
		recent_logs.resize(recent_logs.size() - to_remove)
	_current_iter_log_count = 0
	# Drop this iteration's log groups too, so abandoned turns never reappear in the collapsible log
	for idx in range(recent_log_turns.size() - 1, -1, -1):
		if int(recent_log_turns[idx]["iteration"]) == current_iteration:
			recent_log_turns.remove_at(idx)
	_start_iteration(current_iteration + 1, false)


func alive_community_count() -> int:
	var count: int = 0
	for c in communities:
		if c.alive:
			count += 1
	return count


func can_step_back() -> bool:
	return not _turn_history.is_empty()


func step_back() -> bool:
	## Restores the exact state from before the latest step_turn / End Iteration / Abandon Iteration.
	## Returns false when no history remains. peaceful_end_turns is a live setting and is not rewound.
	if _turn_history.is_empty():
		return false
	var snap: TurnSnapshot = _turn_history.pop_back()
	var live_peaceful_end_turns: int = config.peaceful_end_turns

	config = snap.config
	config.peaceful_end_turns = live_peaceful_end_turns
	grid = snap.grid
	for tile in grid.tiles:
		tile.owner_id = snap.tile_owner_ids[tile.id]
		tile.last_event_summary = String(snap.tile_event_summaries.get(tile.id, ""))
	communities = snap.communities
	rng.set_state(snap.rng_state)

	current_turn = snap.current_turn
	peaceful_turns = snap.peaceful_turns
	current_iteration = snap.current_iteration
	iteration_history.resize(snap.iteration_history_size)
	epoch_total_winners = snap.epoch_total_winners
	epoch_winner_trait_sums = snap.epoch_winner_trait_sums
	epoch_custom_win_counts = snap.epoch_custom_win_counts
	passable_tile_count = snap.passable_tile_count
	spawned_community_count = snap.spawned_community_count
	discarded_community_count = snap.discarded_community_count

	last_turn_report = snap.last_turn_report
	recent_logs = snap.recent_logs
	recent_log_turns = snap.recent_log_turns
	_current_iter_log_count = snap.current_iter_log_count
	return true


func _push_turn_snapshot() -> void:
	var snap := TurnSnapshot.new()
	snap.config = config
	snap.grid = grid
	snap.tile_owner_ids.resize(grid.total_hexes)
	for tile in grid.tiles:
		snap.tile_owner_ids[tile.id] = tile.owner_id
		if not tile.last_event_summary.is_empty():
			snap.tile_event_summaries[tile.id] = tile.last_event_summary
	for comm in communities:
		snap.communities.append(comm.duplicate_community())
	snap.rng_state = rng.get_state()

	snap.current_turn = current_turn
	snap.peaceful_turns = peaceful_turns
	snap.current_iteration = current_iteration
	snap.iteration_history_size = iteration_history.size()
	snap.epoch_total_winners = epoch_total_winners
	snap.epoch_winner_trait_sums = epoch_winner_trait_sums.duplicate()
	snap.epoch_custom_win_counts = epoch_custom_win_counts.duplicate()
	snap.passable_tile_count = passable_tile_count
	snap.spawned_community_count = spawned_community_count
	snap.discarded_community_count = discarded_community_count

	snap.last_turn_report = last_turn_report
	snap.recent_logs = recent_logs.duplicate()
	snap.recent_log_turns = recent_log_turns.duplicate(true)
	snap.current_iter_log_count = _current_iter_log_count

	_turn_history.append(snap)
	if _turn_history.size() > MAX_TURN_HISTORY:
		_turn_history.pop_front()


func step_turn() -> SimEvents.TurnReport:
	_push_turn_snapshot()
	current_turn += 1
	var report := SimEvents.TurnReport.new()
	report.turn_number = current_turn
	_begin_log_turn_group()

	for tile in grid.tiles:
		tile.last_event_summary = ""

	# -------------------------------------------------------------------------
	# Phase 1: Economic Growth
	# -------------------------------------------------------------------------
	for comm in communities:
		if not comm.alive:
			continue
		var total_res: int = comm.total_tile_resources(grid.tiles)
		comm.wealth_growth = CommunityData.snap_value(float(total_res) * maxf(0.0, comm.productivity))
		comm.wealth = CommunityData.snap_value(comm.wealth + comm.wealth_growth)

	# -------------------------------------------------------------------------
	# Phase 2: Pre-Resolution Strength & Wealth Snapshot
	# -------------------------------------------------------------------------
	for comm in communities:
		if not comm.alive:
			comm.snapshot_wealth = 0.0
			comm.snapshot_strength = 0.0
			comm.strength = 0.0
			continue
		comm.snapshot_wealth = comm.wealth
		comm.snapshot_strength = CommunityData.snap_value(comm.wealth * (maxf(0.0, comm.militarism) * 0.01))
		comm.strength = comm.snapshot_strength

	# -------------------------------------------------------------------------
	# Phase 3: Evaluate Single Action per Community (ascending ID order)
	# -------------------------------------------------------------------------
	var intended_actions: Array = []
	for comm in communities:
		if not comm.alive:
			continue
		var act: SimEvents.IntendedAction = _evaluate_community_action(comm)
		intended_actions.append(act)
		# Header counts are per acting community, so 4 attackers on one hex read as 4x Conquest.
		match act.kind:
			SimEvents.ActionKind.CLAIM:
				report.expansion_count += 1
			SimEvents.ActionKind.CONQUER:
				report.conquest_count += 1
			SimEvents.ActionKind.RAID:
				report.raid_count += 1
			_:
				report.rest_count += 1

	# -------------------------------------------------------------------------
	# Phase 4 & 5: Simultaneous Combat, Raid & Loot Demand Calculation
	# -------------------------------------------------------------------------
	var num_communities: int = communities.size()
	var total_damage: Array[float] = []
	total_damage.resize(num_communities)
	total_damage.fill(0.0)

	# Group territorial actions (CLAIM / CONQUER) by target_tile_id
	var actions_by_tile: Dictionary = {}
	var targeted_tile_ids: Array[int] = []
	var raid_actions: Array = []

	for act_item in intended_actions:
		var act: SimEvents.IntendedAction = act_item
		if act.kind == SimEvents.ActionKind.CLAIM or act.kind == SimEvents.ActionKind.CONQUER:
			if not actions_by_tile.has(act.target_tile_id):
				actions_by_tile[act.target_tile_id] = []
				targeted_tile_ids.append(act.target_tile_id)
			var arr: Array = actions_by_tile[act.target_tile_id]
			arr.append(act.actor_id)
		elif act.kind == SimEvents.ActionKind.RAID:
			raid_actions.append(act)

	targeted_tile_ids.sort()

	# Pending loot records: each element is { "looter": int, "victim": int, "raw_loot": float, "is_raid": bool, "ref_idx": int }
	var loot_demands: Array = []
	var pending_tile_owners: Dictionary = {} # tile_id -> new_owner_id

	# --- Phase 4: Resolve Territorial Claims & Conquest Battles ---
	for tid in targeted_tile_ids:
		var tile: HexTileData = grid.tiles[tid]
		var orig_owner: int = tile.owner_id
		var attackers: Array = actions_by_tile[tid]
		attackers.sort()

		var b_rep := SimEvents.BattleReport.new()
		b_rep.tile_id = tid
		b_rep.original_owner_id = orig_owner
		for aid in attackers:
			b_rep.attacker_ids.append(int(aid))

		# Uncontested claim on unowned tile: 0 damage, 0 loot.
		if orig_owner == -1 and attackers.size() == 1:
			var claimant_id: int = int(attackers[0])
			b_rep.is_uncontested_claim = true
			b_rep.winner_id = claimant_id
			b_rep.ownership_changed = true
			pending_tile_owners[tid] = claimant_id
			report.claims_count += 1
			tile.last_event_summary = "Claimed by %s" % communities[claimant_id].community_name
			_log_entry(
				report,
				"claim",
				"%s claims free hex(%d,%d)" % [communities[claimant_id].community_name, tile.col, tile.row],
				""
			)
			report.battles.append(b_rep)
			continue

		# Contested unowned tile OR attack on owned tile.
		var battle_dmg: Dictionary = {} # participant_id -> damage suffered in this tile battle
		for aid_var in attackers:
			var aid_i: int = int(aid_var)
			b_rep.attacker_strengths[aid_i] = communities[aid_i].snapshot_strength
			b_rep.attacker_wealths[aid_i] = communities[aid_i].snapshot_wealth
			b_rep.attacker_devastations[aid_i] = maxf(0.0, communities[aid_i].devastation)
		if orig_owner != -1:
			b_rep.defender_snapshot_wealth = communities[orig_owner].snapshot_wealth
			b_rep.defender_devastation = maxf(0.0, communities[orig_owner].devastation)
			b_rep.raw_damage_by_community[orig_owner] = 0.0
		# Snapshot each participant's wealth before damage is accumulated, so logging stays exact.
		for aid_var in attackers:
			var aid_pre: int = int(aid_var)
			b_rep.raw_damage_by_community[aid_pre] = communities[aid_pre].snapshot_wealth

		var def_strength: float = communities[orig_owner].snapshot_strength if orig_owner != -1 else 0.0
		var def_combat_mult: float = minf(1.0, maxf(0.0, communities[orig_owner].devastation)) if orig_owner != -1 else 1.0
		var def_combat_dmg: float = CommunityData.snap_value(def_strength * def_combat_mult) if orig_owner != -1 else 0.0
		if orig_owner != -1:
			battle_dmg[orig_owner] = 0.0
		for aid in attackers:
			battle_dmg[int(aid)] = 0.0

		# Defender <-> Attacker damage (attacker deals strength * devastation on defender's soil;
		# defender deals base strength, or strength * devastation if devastation < 1).
		if orig_owner != -1:
			var def_taken: float = 0.0
			for aid_var in attackers:
				var aid: int = int(aid_var)
				var att: CommunityData = communities[aid]
				def_taken += CommunityData.snap_value(att.snapshot_strength * maxf(0.0, att.devastation))
				battle_dmg[aid] = CommunityData.snap_value(maxf(0.0, float(battle_dmg.get(aid, 0.0))) + def_combat_dmg)
			battle_dmg[orig_owner] = CommunityData.snap_value(def_taken)

		# Competing attackers clashing in the field deal base strength (no devastation bonus,
		# but devastation < 1 still reduces damage dealt to everyone they combat with).
		if attackers.size() > 1:
			var sum_att_field_dmg: float = 0.0
			var att_field_dmg_map: Dictionary = {}
			for aid_var in attackers:
				var aid: int = int(aid_var)
				var att: CommunityData = communities[aid]
				var field_mult: float = minf(1.0, maxf(0.0, att.devastation))
				var field_dmg: float = CommunityData.snap_value(att.snapshot_strength * field_mult)
				att_field_dmg_map[aid] = field_dmg
				sum_att_field_dmg += field_dmg
			for aid_var in attackers:
				var aid: int = int(aid_var)
				var other_dmg: float = maxf(0.0, sum_att_field_dmg - float(att_field_dmg_map[aid]))
				battle_dmg[aid] = CommunityData.snap_value(maxf(0.0, float(battle_dmg.get(aid, 0.0))) + other_dmg)

		b_rep.damage_by_community = battle_dmg
		for pid in battle_dmg.keys():
			total_damage[int(pid)] = CommunityData.snap_value(total_damage[int(pid)] + float(battle_dmg[pid]))
			b_rep.raw_damage_by_community[int(pid)] = float(battle_dmg[pid])

		# Determine battle winner using pre-combat Strength and survival in this battle.
		var def_survives: bool = false
		if orig_owner != -1:
			def_survives = (communities[orig_owner].snapshot_wealth - float(battle_dmg.get(orig_owner, 0.0))) > 0.0

		var best_attacker_id: int = -1
		var best_attacker_str: float = -1.0
		var best_attacker_tie: float = -1.0

		for aid_var in attackers:
			var aid: int = int(aid_var)
			var att: CommunityData = communities[aid]
			var att_survives: bool = (att.snapshot_wealth - float(battle_dmg.get(aid, 0.0))) > 0.0
			var tie_roll: float = rng.next_float()
			if not att_survives:
				continue
			# If original defender survived, attacker must strictly exceed original defender's pre-combat strength.
			if orig_owner != -1 and def_survives and att.snapshot_strength <= def_strength:
				continue
			if att.snapshot_strength > best_attacker_str or (
				att.snapshot_strength == best_attacker_str and tie_roll > best_attacker_tie
			):
				best_attacker_str = att.snapshot_strength
				best_attacker_tie = tie_roll
				best_attacker_id = aid

		if orig_owner != -1:
			if def_survives and (best_attacker_id == -1 or def_strength >= best_attacker_str):
				# Original defender holds the tile (ties favor original defender; 0 loot).
				b_rep.winner_id = orig_owner
				b_rep.ownership_changed = false
			elif best_attacker_id != -1:
				b_rep.winner_id = best_attacker_id
				b_rep.ownership_changed = true
				pending_tile_owners[tid] = best_attacker_id
				var win_comm: CommunityData = communities[best_attacker_id]
				var raw_conq_loot: float = CommunityData.snap_value(win_comm.snapshot_strength * clampf(win_comm.pillage_effectiveness, 0.0, 1.0))
				b_rep.raw_loot_demand = raw_conq_loot
				loot_demands.append({
					"looter": best_attacker_id,
					"victim": orig_owner,
					"raw_loot": raw_conq_loot,
					"is_raid": false,
					"ref_idx": report.battles.size(),
				})
			else:
				# Neither defender nor any attacker survived this battle -> tile becomes unowned.
				b_rep.winner_id = -1
				b_rep.ownership_changed = true
				pending_tile_owners[tid] = -1
		else:
			# Contested unowned tile
			if best_attacker_id != -1:
				b_rep.winner_id = best_attacker_id
				b_rep.ownership_changed = true
				pending_tile_owners[tid] = best_attacker_id
			else:
				b_rep.winner_id = -1
				b_rep.ownership_changed = false

		report.battles.append(b_rep)

	# --- Phase 5: Resolve Raids Simultaneously ---
	for r_act_item in raid_actions:
		var r_act: SimEvents.IntendedAction = r_act_item
		var att: CommunityData = communities[r_act.actor_id]
		var def_comm: CommunityData = communities[r_act.target_community_id]

		var def_dev_mult: float = minf(1.0, maxf(0.0, def_comm.devastation))
		var att_dmg: float = CommunityData.snap_value(def_comm.snapshot_strength * def_dev_mult * (1.0 - clampf(att.raiding_mobility, 0.0, 1.0)))
		var def_dmg: float = CommunityData.snap_value(att.snapshot_strength * maxf(0.0, att.devastation))
		var raw_raid_loot: float = CommunityData.snap_value(att.snapshot_strength * clampf(att.pillage_effectiveness, 0.0, 1.0))

		total_damage[att.id] = CommunityData.snap_value(total_damage[att.id] + att_dmg)
		total_damage[def_comm.id] = CommunityData.snap_value(total_damage[def_comm.id] + def_dmg)

		var r_rep := SimEvents.RaidReport.new()
		r_rep.attacker_id = att.id
		r_rep.defender_id = def_comm.id
		r_rep.attacker_damage = att_dmg
		r_rep.defender_damage = def_dmg
		r_rep.attacker_snapshot_strength = att.snapshot_strength
		r_rep.defender_snapshot_strength = def_comm.snapshot_strength
		r_rep.raiding_mobility = maxf(0.0, att.raiding_mobility)
		r_rep.devastation = maxf(0.0, att.devastation)
		r_rep.defender_devastation = maxf(0.0, def_comm.devastation)
		r_rep.pillage_effectiveness = clampf(att.pillage_effectiveness, 0.0, 1.0)
		r_rep.defender_snapshot_wealth = def_comm.snapshot_wealth
		r_rep.raw_loot_demand = raw_raid_loot

		loot_demands.append({
			"looter": att.id,
			"victim": def_comm.id,
			"raw_loot": raw_raid_loot,
			"is_raid": true,
			"ref_idx": report.raids.size(),
		})
		report.raids.append(r_rep)

	# -------------------------------------------------------------------------
	# Phase 6: Simultaneous Wealth Conservation (Loot Scaling) & Damage Apply
	# -------------------------------------------------------------------------
	var raw_loot_on_victim: Array[float] = []
	raw_loot_on_victim.resize(num_communities)
	raw_loot_on_victim.fill(0.0)

	for item in loot_demands:
		var vic_id: int = int(item["victim"])
		raw_loot_on_victim[vic_id] += float(item["raw_loot"])

	var loot_gained: Array[float] = []
	loot_gained.resize(num_communities)
	loot_gained.fill(0.0)

	var loot_lost: Array[float] = []
	loot_lost.resize(num_communities)
	loot_lost.fill(0.0)

	for item in loot_demands:
		var looter_id: int = int(item["looter"])
		var vic_id: int = int(item["victim"])
		var raw_amt: float = float(item["raw_loot"])
		var avail_wealth: float = maxf(0.0, communities[vic_id].snapshot_wealth)
		var total_demand: float = raw_loot_on_victim[vic_id]
		var scale_factor: float = 1.0
		if total_demand > avail_wealth and total_demand > 0.0:
			scale_factor = avail_wealth / total_demand
		var actual_loot: float = CommunityData.snap_value(raw_amt * scale_factor)

		loot_gained[looter_id] = CommunityData.snap_value(loot_gained[looter_id] + actual_loot)
		loot_lost[vic_id] = CommunityData.snap_value(loot_lost[vic_id] + actual_loot)

		if bool(item["is_raid"]):
			var r_rep: SimEvents.RaidReport = report.raids[int(item["ref_idx"])]
			r_rep.loot_transferred = actual_loot
			r_rep.loot_scale_factor = scale_factor
		else:
			var b_rep: SimEvents.BattleReport = report.battles[int(item["ref_idx"])]
			b_rep.loot_transferred = actual_loot
			b_rep.loot_scale_factor = scale_factor

	# Apply tile ownership updates from Phase 4
	for tid_key in pending_tile_owners.keys():
		grid.tiles[int(tid_key)].owner_id = int(pending_tile_owners[tid_key])

	# Format battle & raid log entries now that final loot transfers are resolved
	for b_rep_item in report.battles:
		var b_rep: SimEvents.BattleReport = b_rep_item
		if b_rep.is_uncontested_claim:
			continue
		var tile: HexTileData = grid.tiles[b_rep.tile_id]
		var attacker_count: int = b_rep.attacker_ids.size()
		var headline: String = ""
		var lines: Array[String] = []
		if b_rep.original_owner_id != -1:
			# Attack on an owned hex
			var def_comm: CommunityData = communities[b_rep.original_owner_id]
			var def_str: float = def_comm.snapshot_strength
			var def_dev: float = maxf(0.0, b_rep.defender_devastation)
			var def_combat_mult_log: float = minf(1.0, def_dev)
			var def_combat_dmg_log: float = CommunityData.snap_value(def_str * def_combat_mult_log)
			var def_own_dmg: float = float(b_rep.raw_damage_by_community.get(b_rep.original_owner_id, 0.0))

			headline = "Combat at hex (%d,%d) [%s, res %d] - %d attacker(s) vs %s" % [
				tile.col, tile.row, tile.terrain_name(), tile.resource, attacker_count, def_comm.community_name
			]
			lines.append(headline)
			lines.append("")

			# Build Defender's incoming damage breakdown (from every attacker, full devastation)
			var def_dmg_sources: PackedStringArray = PackedStringArray()
			for aid in b_rep.attacker_ids:
				var a_comm: CommunityData = communities[aid]
				var a_str: float = float(b_rep.attacker_strengths.get(aid, a_comm.snapshot_strength))
				var a_dev: float = float(b_rep.attacker_devastations.get(aid, 0.0))
				def_dmg_sources.append("%s*%s from %s" % [
					CommunityData.format_value_full(a_str),
					CommunityData.format_value_full(a_dev),
					a_comm.community_name,
				])
			var def_dealt_str: String = (
				"%s*%s" % [CommunityData.format_value_full(def_str), CommunityData.format_value_full(def_combat_mult_log)]
				if def_combat_mult_log < 1.0
				else CommunityData.format_value_full(def_str)
			)

			lines.append("Defender %s" % def_comm.community_name)
			lines.append("  wealth: %s" % CommunityData.format_value_full(b_rep.defender_snapshot_wealth))
			lines.append("  strength: %s" % CommunityData.format_value_full(def_str))
			lines.append("  devastation: %s" % CommunityData.format_value_full(def_dev))
			lines.append("  Took %s damage (%s)" % [
				CommunityData.format_value_full(def_own_dmg),
				" + ".join(def_dmg_sources),
			])
			lines.append("  Dealt %s to each attacker (%s)" % [
				CommunityData.format_value_full(def_combat_dmg_log),
				def_dealt_str,
			])
			if b_rep.winner_id != -1 and b_rep.winner_id != b_rep.original_owner_id:
				lines.append("  Lost %s loot to %s" % [
					CommunityData.format_value_full(b_rep.loot_transferred),
					communities[b_rep.winner_id].community_name,
				])
			lines.append("")

			# Build each Attacker's block with stats, damage taken by source, damage dealt, and loot taken
			for aid in b_rep.attacker_ids:
				var att_comm: CommunityData = communities[aid]
				var att_w: float = float(b_rep.attacker_wealths.get(aid, att_comm.snapshot_wealth))
				var att_str: float = float(b_rep.attacker_strengths.get(aid, att_comm.snapshot_strength))
				var att_dev: float = float(b_rep.attacker_devastations.get(aid, 0.0))
				var taken: float = float(b_rep.raw_damage_by_community.get(aid, 0.0))

				var took_sources: PackedStringArray = PackedStringArray()
				took_sources.append("%s from %s" % [def_dealt_str, def_comm.community_name])
				for other_id in b_rep.attacker_ids:
					if other_id == aid:
						continue
					var o_comm: CommunityData = communities[other_id]
					var o_str: float = float(b_rep.attacker_strengths.get(other_id, o_comm.snapshot_strength))
					var o_dev: float = float(b_rep.attacker_devastations.get(other_id, 0.0))
					var o_mult: float = minf(1.0, maxf(0.0, o_dev))
					var o_expr: String = (
						"%s*%s from %s" % [
							CommunityData.format_value_full(o_str),
							CommunityData.format_value_full(o_mult),
							o_comm.community_name,
						]
						if o_mult < 1.0
						else "%s from %s" % [CommunityData.format_value_full(o_str), o_comm.community_name]
					)
					took_sources.append(o_expr)

				var dealt_vs_def: float = CommunityData.snap_value(att_str * maxf(0.0, att_dev))
				var dealt_parts: PackedStringArray = PackedStringArray()
				dealt_parts.append("%s to %s (%s*%s)" % [
					CommunityData.format_value_full(dealt_vs_def),
					def_comm.community_name,
					CommunityData.format_value_full(att_str),
					CommunityData.format_value_full(att_dev),
				])
				if b_rep.attacker_ids.size() > 1:
					var att_field_mult: float = minf(1.0, maxf(0.0, att_dev))
					var att_field_dmg: float = CommunityData.snap_value(att_str * att_field_mult)
					var att_field_expr: String = (
						"%s*%s" % [CommunityData.format_value_full(att_str), CommunityData.format_value_full(att_field_mult)]
						if att_field_mult < 1.0
						else CommunityData.format_value_full(att_str)
					)
					for other_id in b_rep.attacker_ids:
						if other_id == aid:
							continue
						dealt_parts.append("%s to %s (%s)" % [
							CommunityData.format_value_full(att_field_dmg),
							communities[other_id].community_name,
							att_field_expr,
						])

				lines.append("Attacker %s" % att_comm.community_name)
				lines.append("  wealth: %s" % CommunityData.format_value_full(att_w))
				lines.append("  strength: %s" % CommunityData.format_value_full(att_str))
				lines.append("  devastation: %s" % CommunityData.format_value_full(att_dev))
				lines.append("  Took %s damage (%s)" % [
					CommunityData.format_value_full(taken),
					" + ".join(took_sources),
				])
				lines.append("  Dealt %s" % ", ".join(dealt_parts))
				if b_rep.winner_id == aid:
					var loot_note: String = "  Looted %s (%s*%s pillage, capped at %s)" % [
						CommunityData.format_value_full(b_rep.loot_transferred),
						CommunityData.format_value_full(att_str),
						CommunityData.format_value_full(clampf(att_comm.pillage_effectiveness, 0.0, 1.0)),
						CommunityData.format_value_full(b_rep.defender_snapshot_wealth),
					]
					if not is_equal_approx(b_rep.loot_scale_factor, 1.0):
						loot_note += ", scaled x%s" % CommunityData.format_value_full(b_rep.loot_scale_factor)
					lines.append(loot_note)
				lines.append("")

			var def_left: float = b_rep.defender_snapshot_wealth - def_own_dmg
			var best_id: int = -1
			var best_str: float = -1.0
			for aid in b_rep.attacker_ids:
				var str_val: float = float(b_rep.attacker_strengths.get(aid, 0.0))
				if str_val > best_str:
					best_str = str_val
					best_id = aid

			lines.append("Outcome")
			lines.append("  Defender %s: %s - %s = %s left -> %s" % [
				def_comm.community_name,
				CommunityData.format_value_full(b_rep.defender_snapshot_wealth),
				CommunityData.format_value_full(def_own_dmg),
				CommunityData.format_value_full(def_left),
				"survived" if def_left > 0.0 else "fell"
			])
			for aid in b_rep.attacker_ids:
				var a_comm: CommunityData = communities[aid]
				var a_w: float = float(b_rep.attacker_wealths.get(aid, a_comm.snapshot_wealth))
				var a_taken: float = float(b_rep.raw_damage_by_community.get(aid, 0.0))
				var a_left: float = a_w - a_taken
				lines.append("  Attacker %s: %s - %s = %s left -> %s" % [
					a_comm.community_name,
					CommunityData.format_value_full(a_w),
					CommunityData.format_value_full(a_taken),
					CommunityData.format_value_full(a_left),
					"survived" if a_left > 0.0 else "fell"
				])
			lines.append("  Strongest attacker: %s (%s) vs Defender %s (%s)" % [
				communities[best_id].community_name if best_id != -1 else "none",
				CommunityData.format_value_full(best_str if best_id != -1 else 0.0),
				def_comm.community_name,
				CommunityData.format_value_full(def_str)
			])
			if b_rep.winner_id == b_rep.original_owner_id:
				lines.append("  Winner: %s holds the hex (ties favor the defender)" % def_comm.community_name)
			elif b_rep.winner_id != -1:
				lines.append("  Winner: %s takes the hex" % communities[b_rep.winner_id].community_name)
			else:
				lines.append("  Winner: none - defender and every attacker fell; the hex reverts to unowned")
		else:
			# Contested unowned hex
			headline = "Skirmish at free hex (%d,%d) [%s, res %d] - %d attacker(s), no owner" % [
				tile.col, tile.row, tile.terrain_name(), tile.resource, attacker_count
			]
			lines.append(headline)
			lines.append("")
			for aid in b_rep.attacker_ids:
				var att_comm2: CommunityData = communities[aid]
				var att_w2: float = float(b_rep.attacker_wealths.get(aid, att_comm2.snapshot_wealth))
				var att_str2: float = float(b_rep.attacker_strengths.get(aid, att_comm2.snapshot_strength))
				var att_dev2: float = float(b_rep.attacker_devastations.get(aid, 0.0))
				var took_parts: PackedStringArray = PackedStringArray()
				var dealt_parts2: PackedStringArray = PackedStringArray()
				var field_mult2: float = minf(1.0, maxf(0.0, att_dev2))
				var field_dmg2: float = CommunityData.snap_value(att_str2 * field_mult2)
				var field_expr2: String = (
					"%s*%s" % [CommunityData.format_value_full(att_str2), CommunityData.format_value_full(field_mult2)]
					if field_mult2 < 1.0
					else CommunityData.format_value_full(att_str2)
				)
				for other_id in b_rep.attacker_ids:
					if other_id == aid:
						continue
					var o_comm2: CommunityData = communities[other_id]
					var o_str: float = float(b_rep.attacker_strengths.get(other_id, 0.0))
					var o_mult: float = minf(1.0, maxf(0.0, float(b_rep.attacker_devastations.get(other_id, 1.0))))
					if o_mult < 1.0:
						took_parts.append("%s*%s from %s" % [
							CommunityData.format_value_full(o_str),
							CommunityData.format_value_full(o_mult),
							o_comm2.community_name,
						])
					else:
						took_parts.append("%s from %s" % [
							CommunityData.format_value_full(o_str),
							o_comm2.community_name,
						])
					dealt_parts2.append("%s to %s (%s)" % [
						CommunityData.format_value_full(field_dmg2),
						o_comm2.community_name,
						field_expr2,
					])
				lines.append("Attacker %s" % att_comm2.community_name)
				lines.append("  wealth: %s" % CommunityData.format_value_full(att_w2))
				lines.append("  strength: %s" % CommunityData.format_value_full(att_str2))
				lines.append("  devastation: %s" % CommunityData.format_value_full(att_dev2))
				lines.append("  Took %s damage (%s)" % [
					CommunityData.format_value_full(float(b_rep.raw_damage_by_community.get(aid, 0.0))),
					" + ".join(took_parts) if not took_parts.is_empty() else "0",
				])
				lines.append("  Dealt %s" % ", ".join(dealt_parts2))
				lines.append("")
			lines.append("Outcome")
			for aid in b_rep.attacker_ids:
				var a_comm2: CommunityData = communities[aid]
				var a_w2: float = float(b_rep.attacker_wealths.get(aid, a_comm2.snapshot_wealth))
				var a_taken2: float = float(b_rep.raw_damage_by_community.get(aid, 0.0))
				var a_left2: float = a_w2 - a_taken2
				lines.append("  Attacker %s: %s - %s = %s left -> %s" % [
					a_comm2.community_name,
					CommunityData.format_value_full(a_w2),
					CommunityData.format_value_full(a_taken2),
					CommunityData.format_value_full(a_left2),
					"survived" if a_left2 > 0.0 else "fell"
				])
			if b_rep.winner_id != -1:
				lines.append("  Winner: %s claims the free hex (highest surviving strength)" % communities[b_rep.winner_id].community_name)
			else:
				lines.append("  Winner: none - no attacker survived; the hex stays unowned")
		b_rep.summary = headline
		b_rep.detail = "\n".join(lines)
		tile.last_event_summary = "[Iter %d | T%d] %s" % [current_iteration, current_turn, headline]
		_log_entry(report, "combat", headline, b_rep.detail)

	for r_rep_item in report.raids:
		var r_rep: SimEvents.RaidReport = r_rep_item
		var raid_att: CommunityData = communities[r_rep.attacker_id]
		var raid_def: CommunityData = communities[r_rep.defender_id]
		var raid_headline: String = "Raid: %s -> %s" % [raid_att.community_name, raid_def.community_name]
		var raid_lines: Array[String] = []
		raid_lines.append(raid_headline)
		raid_lines.append("")
		var r_def_dev: float = maxf(0.0, r_rep.defender_devastation)
		var r_def_mult: float = minf(1.0, r_def_dev)
		var r_att_took_expr: String = (
			"%s*%s*(1-%s) from %s" % [
				CommunityData.format_value_full(r_rep.defender_snapshot_strength),
				CommunityData.format_value_full(r_def_mult),
				CommunityData.format_value_full(r_rep.raiding_mobility),
				raid_def.community_name,
			]
			if r_def_mult < 1.0
			else "%s*(1-%s) from %s" % [
				CommunityData.format_value_full(r_rep.defender_snapshot_strength),
				CommunityData.format_value_full(r_rep.raiding_mobility),
				raid_def.community_name,
			]
		)
		var r_def_took_expr: String = "%s*%s from %s" % [
			CommunityData.format_value_full(r_rep.attacker_snapshot_strength),
			CommunityData.format_value_full(r_rep.devastation),
			raid_att.community_name,
		]
		var r_loot_note: String = "  Looted %s (%s*%s pillage, capped at %s)" % [
			CommunityData.format_value_full(r_rep.loot_transferred),
			CommunityData.format_value_full(r_rep.attacker_snapshot_strength),
			CommunityData.format_value_full(r_rep.pillage_effectiveness),
			CommunityData.format_value_full(r_rep.defender_snapshot_wealth),
		]
		if not is_equal_approx(r_rep.loot_scale_factor, 1.0):
			r_loot_note += ", scaled x%s" % CommunityData.format_value_full(r_rep.loot_scale_factor)

		raid_lines.append("Raider %s" % raid_att.community_name)
		raid_lines.append("  wealth: %s" % CommunityData.format_value_full(raid_att.snapshot_wealth))
		raid_lines.append("  strength: %s" % CommunityData.format_value_full(r_rep.attacker_snapshot_strength))
		raid_lines.append("  devastation: %s" % CommunityData.format_value_full(r_rep.devastation))
		raid_lines.append("  raid mobility: %s" % CommunityData.format_value_full(r_rep.raiding_mobility))
		raid_lines.append("  Took %s damage (%s)" % [
			CommunityData.format_value_full(r_rep.attacker_damage),
			r_att_took_expr,
		])
		raid_lines.append("  Dealt %s damage (%s*%s to %s)" % [
			CommunityData.format_value_full(r_rep.defender_damage),
			CommunityData.format_value_full(r_rep.attacker_snapshot_strength),
			CommunityData.format_value_full(r_rep.devastation),
			raid_def.community_name,
		])
		raid_lines.append(r_loot_note)
		raid_lines.append("")
		raid_lines.append("Defender %s" % raid_def.community_name)
		raid_lines.append("  wealth: %s" % CommunityData.format_value_full(r_rep.defender_snapshot_wealth))
		raid_lines.append("  strength: %s" % CommunityData.format_value_full(r_rep.defender_snapshot_strength))
		raid_lines.append("  devastation: %s" % CommunityData.format_value_full(r_def_dev))
		raid_lines.append("  Took %s damage (%s)" % [
			CommunityData.format_value_full(r_rep.defender_damage),
			r_def_took_expr,
		])
		raid_lines.append("  Dealt %s damage (%s)" % [
			CommunityData.format_value_full(r_rep.attacker_damage),
			r_att_took_expr.replace(" from " + raid_def.community_name, " to " + raid_att.community_name),
		])
		raid_lines.append("  Lost %s loot to %s" % [
			CommunityData.format_value_full(r_rep.loot_transferred),
			raid_att.community_name,
		])
		raid_lines.append("")
		raid_lines.append("Outcome")
		raid_lines.append("  Raider %s: %s - %s + %s = %s" % [
			raid_att.community_name,
			CommunityData.format_value_full(raid_att.snapshot_wealth),
			CommunityData.format_value_full(r_rep.attacker_damage),
			CommunityData.format_value_full(r_rep.loot_transferred),
			CommunityData.format_value_full(raid_att.snapshot_wealth - r_rep.attacker_damage + r_rep.loot_transferred),
		])
		raid_lines.append("  Defender %s: %s - %s - %s = %s" % [
			raid_def.community_name,
			CommunityData.format_value_full(r_rep.defender_snapshot_wealth),
			CommunityData.format_value_full(r_rep.defender_damage),
			CommunityData.format_value_full(r_rep.loot_transferred),
			CommunityData.format_value_full(r_rep.defender_snapshot_wealth - r_rep.defender_damage - r_rep.loot_transferred),
		])
		r_rep.summary = raid_headline
		r_rep.detail = "\n".join(raid_lines)
		_log_entry(report, "raid", raid_headline, r_rep.detail)

	# Apply all accumulated damage and loot transfers simultaneously
	for comm in communities:
		if not comm.alive:
			continue
		comm.wealth = CommunityData.snap_value(comm.wealth - total_damage[comm.id] - loot_lost[comm.id] + loot_gained[comm.id])

	# -------------------------------------------------------------------------
	# Phase 7: Elimination (Wealth <= 0 OR 0 Owned Tiles) & Finalize Turn State
	# -------------------------------------------------------------------------
	for comm in communities:
		if not comm.alive:
			continue
		if comm.wealth <= 0.0:
			_eliminate_community(comm, report, "perished (wealth depleted)", total_damage, loot_lost, loot_gained)

	# Release territory of wealth-eliminated communities and rebuild owned_tile_ids
	for comm in communities:
		comm.owned_tile_ids.clear()

	for tile in grid.tiles:
		if tile.owner_id != -1:
			if not communities[tile.owner_id].alive:
				tile.owner_id = -1
			else:
				communities[tile.owner_id].owned_tile_ids.append(tile.id)

	# Eliminate any surviving community that now owns zero tiles
	for comm in communities:
		if not comm.alive:
			continue
		if comm.owned_tile_ids.is_empty():
			_eliminate_community(comm, report, "lost all territory (0 hexes)", total_damage, loot_lost, loot_gained)

	# Refresh post-turn preview stats for HUD inspection
	for comm in communities:
		if not comm.alive:
			continue
		var next_res: int = comm.total_tile_resources(grid.tiles)
		comm.wealth_growth = CommunityData.snap_value(float(next_res) * maxf(0.0, comm.productivity))
		comm.strength = CommunityData.snap_value(comm.wealth * (maxf(0.0, comm.militarism) * 0.01))

	# Per-turn action counts for the collapsible log header (acting communities only; a defender is never counted)
	_set_current_log_turn_summary(_format_turn_log_summary(report))

	# Track peaceful turns (no expansion claims, conquest attacks, or raids)
	var had_expansion_or_aggression: bool = (not report.battles.is_empty()) or (not report.raids.is_empty())
	if had_expansion_or_aggression:
		peaceful_turns = 0
	else:
		peaceful_turns += 1

	# Sync live peaceful_end_turns in case player edited config mid-iteration
	if _epoch_base_config != null and config != null:
		_epoch_base_config.peaceful_end_turns = maxi(1, config.peaceful_end_turns)

	# Check iteration termination conditions
	var remaining_alive: Array[CommunityData] = []
	for comm in communities:
		if comm.alive:
			remaining_alive.append(comm)

	var end_limit: int = maxi(1, config.peaceful_end_turns)
	var should_end_iter: bool = false
	var end_reason: String = ""

	if remaining_alive.size() == 1:
		should_end_iter = true
		end_reason = "Sole Survivor"
	elif remaining_alive.is_empty():
		should_end_iter = true
		end_reason = "Mutual Elimination"
	elif peaceful_turns >= end_limit:
		should_end_iter = true
		end_reason = "Peaceful End (%d quiet turns)" % peaceful_turns

	if should_end_iter:
		var summary: SimEvents.IterationSummary = _record_iteration_completion(remaining_alive, end_reason, report)
		report.iteration_ended = true
		report.iteration_summary = summary
		_start_iteration(current_iteration + 1, false)

	last_turn_report = report
	return report


func _eliminate_community(
	comm: CommunityData,
	report: SimEvents.TurnReport,
	reason: String,
	total_damage: Array[float],
	loot_lost: Array[float],
	loot_gained: Array[float]
) -> void:
	comm.alive = false
	comm.wealth = 0.0
	comm.wealth_growth = 0.0
	comm.strength = 0.0
	comm.eliminated_on_turn = current_turn
	comm.last_action_type = "ELIMINATED"
	report.eliminated_ids.append(comm.id)
	var elim_msg: String = "Elimination: %s %s" % [comm.community_name, reason]
	var elim_detail: String = (
		"  wealth after growth %s - %s damage - %s loot lost + %s loot gained = %s -> eliminated" % [
			CommunityData.format_value_full(comm.snapshot_wealth + comm.wealth_growth),
			CommunityData.format_value_full(total_damage[comm.id]),
			CommunityData.format_value_full(loot_lost[comm.id]),
			CommunityData.format_value_full(loot_gained[comm.id]),
			CommunityData.format_value_full(comm.wealth)
		]
	)
	_log_entry(report, "elimination", elim_msg, elim_detail)


func _record_iteration_completion(winners: Array[CommunityData], reason: String, report: SimEvents.TurnReport = null) -> SimEvents.IterationSummary:
	var summary := SimEvents.IterationSummary.new()
	summary.iteration_number = current_iteration
	summary.iteration_seed = config.world_seed
	summary.end_turn = current_turn
	summary.end_reason = reason
	summary.winner_count = winners.size()

	for t_key in SimConfig.TRAIT_KEYS:
		summary.winner_trait_means[t_key] = 0.0

	if not winners.is_empty():
		for w in winners:
			var disp_name: String = ("* " + w.community_name) if w.is_custom else w.community_name
			summary.winner_names.append(disp_name)
			if w.is_custom and w.custom_uid != -1 and epoch_custom_win_counts.has(w.custom_uid):
				epoch_custom_win_counts[w.custom_uid] = int(epoch_custom_win_counts[w.custom_uid]) + 1
			for t_key in SimConfig.TRAIT_KEYS:
				var val: float = float(w.get(t_key))
				summary.winner_trait_means[t_key] = float(summary.winner_trait_means[t_key]) + val
				epoch_winner_trait_sums[t_key] = float(epoch_winner_trait_sums.get(t_key, 0.0)) + val
		var inv_count: float = 1.0 / float(winners.size())
		for t_key in SimConfig.TRAIT_KEYS:
			summary.winner_trait_means[t_key] = float(summary.winner_trait_means[t_key]) * inv_count
		epoch_total_winners += winners.size()

	iteration_history.append(summary)

	var win_list_str: String = ", ".join(summary.winner_names) if not summary.winner_names.is_empty() else "None"
	var done_msg: String = "Iteration %d complete - %s at turn %d: %d winner(s): %s" % [
		summary.iteration_number,
		summary.end_reason,
		summary.end_turn,
		summary.winner_count,
		win_list_str,
	]
	_log_entry(report, "iteration", done_msg, "")
	return summary


func _evaluate_community_action(comm: CommunityData) -> SimEvents.IntendedAction:
	var act := SimEvents.IntendedAction.new()
	act.actor_id = comm.id
	act.kind = SimEvents.ActionKind.NONE

	if comm.owned_tile_ids.is_empty():
		comm.last_action_type = "NONE"
		comm.last_decision_trace = "Owns 0 hexes; cannot expand or raid."
		act.trace = comm.last_decision_trace
		return act

	# Step 1: Grabbiness gate
	var grab_roll: float = rng.next_float()
	if grab_roll >= comm.grabbiness:
		comm.last_action_type = "NONE"
		comm.last_decision_trace = "Rested (grabbiness roll %.2f >= %.2f)." % [grab_roll, comm.grabbiness]
		act.trace = comm.last_decision_trace
		return act

	# Gather unique adjacent non-owned passable GROUND hexes and adjacent rival communities
	var seen_tiles := PackedByteArray()
	seen_tiles.resize(grid.total_hexes)
	seen_tiles.fill(0)

	var free_tiles: Array[int] = []
	var rival_tiles: Array[int] = []
	var seen_rivals: Dictionary = {}
	var rival_ids: Array[int] = []

	for owned_tid in comm.owned_tile_ids:
		for nid in grid.get_neighbors(owned_tid):
			if seen_tiles[nid] != 0:
				continue
			seen_tiles[nid] = 1
			var n_tile: HexTileData = grid.tiles[nid]
			if not n_tile.is_passable() or n_tile.owner_id == comm.id:
				continue
			if n_tile.owner_id == -1:
				free_tiles.append(nid)
			elif communities[n_tile.owner_id].alive:
				rival_tiles.append(nid)
				if not seen_rivals.has(n_tile.owner_id):
					seen_rivals[n_tile.owner_id] = true
					rival_ids.append(n_tile.owner_id)

	free_tiles.sort()
	rival_tiles.sort()
	rival_ids.sort()

	if free_tiles.is_empty() and rival_ids.is_empty():
		comm.last_action_type = "NONE"
		comm.last_decision_trace = "Grabbiness passed, but no adjacent passable unowned or rival hexes exist."
		act.trace = comm.last_decision_trace
		return act

	# Pick best free tile if any exist (highest resource, seeded PRNG tie-breaker)
	var best_free_tid: int = _pick_best_free_tile(free_tiles)

	# If only free tiles exist (no adjacent rivals), claim best free tile
	if rival_ids.is_empty():
		act.kind = SimEvents.ActionKind.CLAIM
		act.target_tile_id = best_free_tid
		var ft: HexTileData = grid.tiles[best_free_tid]
		comm.last_action_type = "CLAIM"
		comm.last_decision_trace = "Claimed free hex (%d,%d) [res %d]; no adjacent rivals." % [ft.col, ft.row, ft.resource]
		act.trace = comm.last_decision_trace
		return act

	# Step 2: Pacifist check (aggressiveness == 0) & Aggressiveness multiplier roll
	if comm.aggressiveness <= 0.0:
		if best_free_tid != -1:
			act.kind = SimEvents.ActionKind.CLAIM
			act.target_tile_id = best_free_tid
			var ft: HexTileData = grid.tiles[best_free_tid]
			comm.last_action_type = "CLAIM"
			comm.last_decision_trace = "Pacifist (aggr 0.0) -> claimed free hex (%d,%d) [res %d]." % [ft.col, ft.row, ft.resource]
		else:
			comm.last_action_type = "NONE"
			comm.last_decision_trace = "Pacifist (aggr 0.0) with no free hexes -> stayed peaceful."
		act.trace = comm.last_decision_trace
		return act

	var agg_roll: float = rng.next_float()
	if agg_roll >= comm.aggressiveness:
		if best_free_tid != -1:
			act.kind = SimEvents.ActionKind.CLAIM
			act.target_tile_id = best_free_tid
			var ft: HexTileData = grid.tiles[best_free_tid]
			comm.last_action_type = "CLAIM"
			comm.last_decision_trace = "Peaceful turn (aggr roll %.2f >= %.2f) -> claimed free hex (%d,%d) [res %d]." % [
				agg_roll, comm.aggressiveness, ft.col, ft.row, ft.resource
			]
		else:
			comm.last_action_type = "NONE"
			comm.last_decision_trace = "Wanted expansion, but aggr roll %.2f >= %.2f and no free hexes -> waited." % [
				agg_roll, comm.aggressiveness
			]
		act.trace = comm.last_decision_trace
		return act

	# Step 3: Aggressive mode -> evaluate best winnable Conquest and best Raid
	var best_conq_tid: int = -1
	var best_conq_gain: float = -INF
	var best_conq_tie: float = -1.0

	for rtid in rival_tiles:
		var rtile: HexTileData = grid.tiles[rtid]
		var def_comm: CommunityData = communities[rtile.owner_id]
		var tie_roll: float = rng.next_float()
		var def_dev_mult_c: float = minf(1.0, maxf(0.0, def_comm.devastation))
		var expected_self_dmg: float = CommunityData.snap_value(def_comm.snapshot_strength * def_dev_mult_c)
		# Conquest is never initiated unless attacker strictly out-strengths defender and survives 1v1 combat
		if comm.snapshot_strength <= def_comm.snapshot_strength:
			continue
		if (comm.snapshot_wealth - expected_self_dmg) <= 0.0:
			continue
		var expected_loot: float = minf(
			def_comm.snapshot_wealth,
			comm.snapshot_strength * clampf(comm.pillage_effectiveness, 0.0, 1.0)
		)
		var tile_yield_value: float = maxf(0.0, comm.payoff_horizon) * float(rtile.resource) * maxf(0.0, comm.productivity)
		var net_conq_gain: float = tile_yield_value + expected_loot - expected_self_dmg
		if net_conq_gain > best_conq_gain or (net_conq_gain == best_conq_gain and tie_roll > best_conq_tie):
			best_conq_gain = net_conq_gain
			best_conq_tie = tie_roll
			best_conq_tid = rtid

	var best_raid_target: int = -1
	var best_raid_gain: float = -INF
	var best_raid_tie: float = -1.0

	for rid in rival_ids:
		var def_comm: CommunityData = communities[rid]
		var tie_roll: float = rng.next_float()
		var exp_loot: float = minf(
			def_comm.snapshot_wealth,
			comm.snapshot_strength * clampf(comm.pillage_effectiveness, 0.0, 1.0)
		)
		var def_dev_mult_r: float = minf(1.0, maxf(0.0, def_comm.devastation))
		var exp_self_dmg: float = def_comm.snapshot_strength * def_dev_mult_r * (1.0 - clampf(comm.raiding_mobility, 0.0, 1.0))
		var net_raid_gain: float = exp_loot - exp_self_dmg
		if net_raid_gain > best_raid_gain or (net_raid_gain == best_raid_gain and tie_roll > best_raid_tie):
			best_raid_gain = net_raid_gain
			best_raid_tie = tie_roll
			best_raid_target = rid

	var raid_viable: bool = false
	var negative_raid_note: String = ""
	if best_raid_target != -1:
		if best_raid_gain >= 0.0:
			raid_viable = true
		elif comm.aggressiveness >= 1.0:
			# Berserker: always raids even when net negative
			raid_viable = true
			negative_raid_note = " [berserker net-neg %.1f]" % best_raid_gain
		elif comm.aggressiveness > config.spite_raid_threshold:
			var denom_span: float = maxf(0.01, 1.0 - config.spite_raid_threshold)
			var excess: float = (comm.aggressiveness - config.spite_raid_threshold) / denom_span
			var loss_ratio: float = (-best_raid_gain) / maxf(comm.snapshot_wealth, 0.001)
			var max_tol: float = maxf(0.001, excess * config.max_spite_loss_ratio)
			var accept_prob: float = excess * clampf(1.0 - (loss_ratio / max_tol), 0.0, 1.0)
			var neg_roll: float = rng.next_float()
			if neg_roll < accept_prob:
				raid_viable = true
				negative_raid_note = " [high-aggr net-neg %.1f, p=%.2f]" % [best_raid_gain, accept_prob]

	var conq_viable: bool = (best_conq_tid != -1)

	# Step 4: Choose between Conquest and Raid (or fall back to free tile if neither is viable)
	if conq_viable and raid_viable:
		var gain_diff: float = (best_raid_gain - best_conq_gain) / maxf(comm.snapshot_wealth, 1.0)
		var raid_prob: float = clampf(comm.raid_bias + config.k_econ * gain_diff, 0.0, 1.0)
		var choice_roll: float = rng.next_float()
		if choice_roll < raid_prob:
			act.kind = SimEvents.ActionKind.RAID
			act.target_community_id = best_raid_target
			act.expected_gain = best_raid_gain
			comm.last_action_type = "RAID"
			comm.last_decision_trace = "Chose RAID on %s (exp %+.1f vs conq %+.1f, p_raid=%.2f)%s." % [
				communities[best_raid_target].community_name, best_raid_gain, best_conq_gain, raid_prob, negative_raid_note
			]
		else:
			act.kind = SimEvents.ActionKind.CONQUER
			act.target_tile_id = best_conq_tid
			act.expected_gain = best_conq_gain
			var ct: HexTileData = grid.tiles[best_conq_tid]
			comm.last_action_type = "CONQUER"
			comm.last_decision_trace = "Chose CONQUER (%d,%d) of %s (exp %+.1f vs raid %+.1f, p_raid=%.2f)." % [
				ct.col, ct.row, communities[ct.owner_id].community_name, best_conq_gain, best_raid_gain, raid_prob
			]
	elif conq_viable:
		act.kind = SimEvents.ActionKind.CONQUER
		act.target_tile_id = best_conq_tid
		act.expected_gain = best_conq_gain
		var ct: HexTileData = grid.tiles[best_conq_tid]
		comm.last_action_type = "CONQUER"
		comm.last_decision_trace = "Conquering (%d,%d) from %s (exp %+.1f; raid unattractive)." % [
			ct.col, ct.row, communities[ct.owner_id].community_name, best_conq_gain
		]
	elif raid_viable:
		act.kind = SimEvents.ActionKind.RAID
		act.target_community_id = best_raid_target
		act.expected_gain = best_raid_gain
		comm.last_action_type = "RAID"
		comm.last_decision_trace = "No winnable conquest -> RAID %s (exp %+.1f)%s." % [
			communities[best_raid_target].community_name, best_raid_gain, negative_raid_note
		]
	else:
		# Grabbiness passed earlier, but attack was rejected (no winnable conquest & raid too negative) -> fallback to free tile if available!
		if best_free_tid != -1:
			act.kind = SimEvents.ActionKind.CLAIM
			act.target_tile_id = best_free_tid
			var ft: HexTileData = grid.tiles[best_free_tid]
			comm.last_action_type = "CLAIM"
			comm.last_decision_trace = "No winnable conquest & raid too costly (%.1f) -> claimed free hex (%d,%d) [res %d]." % [
				best_raid_gain, ft.col, ft.row, ft.resource
			]
		else:
			comm.last_action_type = "NONE"
			comm.last_decision_trace = "No winnable conquest & rejected costly raid (%.1f); no free hexes." % best_raid_gain

	act.trace = comm.last_decision_trace
	return act


func _pick_best_free_tile(free_tile_ids: Array[int]) -> int:
	if free_tile_ids.is_empty():
		return -1
	var best_id: int = -1
	var best_res: int = -1
	var best_tie: float = -1.0
	for tid in free_tile_ids:
		var res_val: int = grid.tiles[tid].resource
		var tie_roll: float = rng.next_float()
		if res_val > best_res or (res_val == best_res and tie_roll > best_tie):
			best_res = res_val
			best_tie = tie_roll
			best_id = tid
	return best_id


func _push_log(line: String) -> void:
	recent_logs.append(line)
	_current_iter_log_count += 1
	if recent_logs.size() > MAX_STORED_LOGS:
		recent_logs.remove_at(0)
		_current_iter_log_count = mini(_current_iter_log_count, recent_logs.size())


func _begin_log_turn_group() -> void:
	## Opens the group that this turn's log entries are collected into.
	recent_log_turns.append({
		"iteration": current_iteration,
		"turn": current_turn,
		"entries": [],
		"summary": "",
	})
	while recent_log_turns.size() > MAX_STORED_LOG_TURNS:
		recent_log_turns.remove_at(0)


func _set_current_log_turn_summary(summary: String) -> void:
	if recent_log_turns.is_empty():
		_begin_log_turn_group()
	recent_log_turns[recent_log_turns.size() - 1]["summary"] = summary


func _format_turn_log_summary(report: SimEvents.TurnReport) -> String:
	## "3xClaims, 1xAttacks, 1xRaids, 3xRests" - zero categories are omitted.
	## Counts are per acting community, so 4 attackers on one hex read as 4xAttacks.
	var parts: PackedStringArray = PackedStringArray()
	if report.expansion_count > 0:
		parts.append("%dxClaims" % report.expansion_count)
	if report.conquest_count > 0:
		parts.append("%dxAttacks" % report.conquest_count)
	if report.raid_count > 0:
		parts.append("%dxRaids" % report.raid_count)
	if report.rest_count > 0:
		parts.append("%dxRests" % report.rest_count)
	if not report.eliminated_ids.is_empty():
		parts.append("%dxEliminations" % report.eliminated_ids.size())
	return ", ".join(parts)


func _current_log_turn_entries() -> Array:
	if recent_log_turns.is_empty():
		_begin_log_turn_group()
	return recent_log_turns[recent_log_turns.size() - 1]["entries"]


func _log_entry(report: SimEvents.TurnReport, kind: String, summary: String, detail: String) -> void:
	## Records one event for the collapsible log and mirrors it into the flat text stream.
	var entry := SimEvents.LogEntry.new()
	entry.kind = kind
	entry.summary = summary
	entry.detail = detail
	entry.iteration = current_iteration
	entry.turn = current_turn
	if report != null:
		report.log_entries.append(entry)
		report.log_lines.append(summary)
		if not detail.is_empty():
			report.log_lines.append(detail)
	_current_log_turn_entries().append(entry)
	_push_log("[Iter %d | T%d] %s" % [current_iteration, current_turn, summary])
	if not detail.is_empty():
		_push_log(detail)


func compute_state_hash() -> int:
	## Deterministic 64-bit state digest over iteration, turn, PRNG state, tile ownership, and exact IEEE-754 wealth bits.
	var h: int = 1469598103934665603 # FNV-1a offset basis (signed 64-bit safe)
	h = (h ^ current_iteration) * 1099511628211
	h = (h ^ current_turn) * 1099511628211
	h = (h ^ peaceful_turns) * 1099511628211
	h = (h ^ epoch_total_winners) * 1099511628211
	h = (h ^ iteration_history.size()) * 1099511628211
	h = (h ^ rng.get_state()) * 1099511628211
	for tile in grid.tiles:
		h = (h ^ (tile.owner_id + 2)) * 1099511628211
		h = (h ^ tile.resource) * 1099511628211
	for comm in communities:
		var alive_bit: int = 1 if comm.alive else 0
		h = (h ^ alive_bit) * 1099511628211
		var bytes: PackedByteArray = var_to_bytes(comm.wealth)
		for b in bytes:
			h = (h ^ int(b)) * 1099511628211
	return h
