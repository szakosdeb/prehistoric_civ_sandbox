extends SceneTree

## Headless CLI verification suite:
## Run via: godot --headless -s res://tests/test_determinism.gd


func _init() -> void:
	var all_passed: bool = true
	all_passed = _test_multi_seed_determinism() and all_passed
	all_passed = _test_hex_and_passable_community_caps() and all_passed
	all_passed = _test_trait_distribution_bounds_and_means() and all_passed
	all_passed = _test_uniform_trait_generation() and all_passed
	all_passed = _test_pacifist_never_attacks() and all_passed
	all_passed = _test_zero_tile_elimination() and all_passed
	all_passed = _test_iterations_peaceful_end_and_epoch_means() and all_passed
	all_passed = _test_manual_end_and_abandon_iteration() and all_passed
	all_passed = _test_custom_communities_replacement() and all_passed
	all_passed = _test_step_back_restores_and_replays() and all_passed
	all_passed = _test_step_back_across_iterations_and_limits() and all_passed
	all_passed = _test_display_formatting_and_collapsible_log() and all_passed
	all_passed = _test_two_decimal_precision_and_turn_summary() and all_passed
	all_passed = _test_devastation_below_one_reduces_all_combat_damage() and all_passed

	if all_passed:
		print("[DeterminismSuite] ALL TESTS PASSED.")
		quit(0)
	else:
		printerr("[DeterminismSuite] TEST FAILURES DETECTED.")
		quit(1)


func _test_multi_seed_determinism() -> bool:
	for test_seed in [100000, 42, 777777]:
		var cfg := SimConfig.new()
		cfg.world_seed = test_seed
		cfg.hex_count = 864
		cfg.requested_community_count = 16

		var sim_a := Simulation.new()
		var sim_b := Simulation.new()
		sim_a.initialize_world(cfg)
		sim_b.initialize_world(cfg)

		if sim_a.compute_state_hash() != sim_b.compute_state_hash():
			printerr("Initial world hash mismatch for seed %d" % test_seed)
			return false

		for turn_idx in range(1, 121):
			sim_a.step_turn()
			sim_b.step_turn()
			if sim_a.compute_state_hash() != sim_b.compute_state_hash():
				printerr("Turn %d hash mismatch for seed %d" % [turn_idx, test_seed])
				return false

	print("[PASS] Bit-exact 120-turn determinism across 3 seeds.")
	return true


func _test_hex_and_passable_community_caps() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 12345
	cfg.hex_count = 1500 # Above 864 cap
	cfg.requested_community_count = 999

	var sim := Simulation.new()
	sim.initialize_world(cfg)

	if sim.grid.total_hexes != 864:
		printerr("Expected hex_count capped at 864, got %d" % sim.grid.total_hexes)
		return false

	if sim.spawned_community_count != sim.passable_tile_count:
		printerr("Expected spawned communities (%d) == passable hexes (%d)" % [
			sim.spawned_community_count, sim.passable_tile_count
		])
		return false

	for comm in sim.communities:
		for tid in comm.owned_tile_ids:
			if not sim.grid.tiles[tid].is_passable():
				printerr("Community %d spawned on impassable tile %d!" % [comm.id, tid])
				return false

	# Also test exact non-rectangular hex count (e.g. 100 hexes)
	cfg.hex_count = 100
	cfg.requested_community_count = 8
	sim.initialize_world(cfg)
	if sim.grid.total_hexes != 100:
		printerr("Expected exact 100 hexes, got %d" % sim.grid.total_hexes)
		return false

	print("[PASS] 864-hex cap, exact hex count, and passable-tile community cap verified.")
	return true


func _test_trait_distribution_bounds_and_means() -> bool:
	var cfg := SimConfig.new()
	var rng := SimRng.new(20261230)
	var n: int = 2000

	for t_key in SimConfig.TRAIT_KEYS:
		var info: Dictionary = cfg.trait_distributions[t_key]
		var capped_right: bool = bool(info.get("capped_right", false))
		var label_str: String = String(info.get("label", ""))
		var expected_suffix: String = "(min 0, max 1)" if capped_right else "(min 0, uncapped)"
		if not label_str.ends_with(expected_suffix):
			printerr("Inconsistent label description '%s' (expected suffix '%s')" % [label_str, expected_suffix])
			return false

		var target_mean: float = float(info["mean"])
		var sum_v: float = 0.0
		for _i in range(n):
			var v: float = cfg.sample_trait(t_key, rng)
			if v < -1e-6:
				printerr("Trait %s sample %.4f below 0!" % [t_key, v])
				return false
			if capped_right and v > 1.0 + 1e-6:
				printerr("Capped trait %s sample %.4f above 1.0!" % [t_key, v])
				return false
			sum_v += v
		var emp_mean: float = sum_v / float(n)
		var tol: float = maxf(0.12, target_mean * 0.12)
		if absf(emp_mean - target_mean) > tol:
			printerr("Trait %s empirical mean %.3f drifted from target %.3f" % [t_key, emp_mean, target_mean])
			return false

	print("[PASS] All 9 normal trait distributions have uniform labels, 0 floor, optional 1.0 cap, and accurate means.")
	return true


func _test_uniform_trait_generation() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 424242
	cfg.hex_count = 160
	cfg.requested_community_count = 14
	cfg.water_ratio = 0.05
	cfg.mountain_ratio = 0.05

	# Enable Uniform on specific traits with distinct means, leave others non-uniform
	cfg.trait_distributions["productivity"]["mean"] = 2.35
	cfg.trait_distributions["productivity"]["uniform"] = true
	cfg.trait_distributions["aggressiveness"]["mean"] = 0.65
	cfg.trait_distributions["aggressiveness"]["uniform"] = true
	cfg.trait_distributions["payoff_horizon"]["mean"] = 14.5
	cfg.trait_distributions["payoff_horizon"]["uniform"] = true

	# Verify creating a custom community while Uniform is checked initializes those traits to the Uniform means
	var ui_rng := SimRng.new(999)
	var c_init_check: CustomCommunitySpec = cfg.create_random_custom_community(ui_rng)
	if not is_equal_approx(c_init_check.productivity, 2.35) or not is_equal_approx(c_init_check.aggressiveness, 0.65) or not is_equal_approx(c_init_check.payoff_horizon, 14.5):
		printerr("Newly created custom community did not inherit Uniform trait means! (prod=%.2f, aggr=%.2f, horiz=%.2f)" % [
			c_init_check.productivity, c_init_check.aggressiveness, c_init_check.payoff_horizon
		])
		return false
	cfg.custom_communities.clear()

	# Add 2 custom communities with overridden custom values to verify custom communities keep their edited traits
	var c1: CustomCommunitySpec = cfg.create_random_custom_community(ui_rng)
	c1.community_name = "CustomOutlierA"
	c1.productivity = 7.75
	c1.aggressiveness = 0.15
	c1.payoff_horizon = 3.0

	var c2: CustomCommunitySpec = cfg.create_random_custom_community(ui_rng)
	c2.community_name = "CustomOutlierB"
	c2.productivity = 0.45
	c2.aggressiveness = 0.95
	c2.payoff_horizon = 30.0

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)

	# Check across multiple iterations in the epoch
	for _iter_idx in range(3):
		var non_custom_count: int = 0
		var custom_count: int = 0
		var saw_militarism_variance: bool = false
		var first_non_custom_mil: float = -1.0

		for comm in sim.communities:
			if comm.is_custom:
				custom_count += 1
				if comm.community_name == "CustomOutlierA":
					if not is_equal_approx(comm.productivity, 7.75) or not is_equal_approx(comm.aggressiveness, 0.15):
						printerr("Uniform flag overwrote CustomOutlierA's custom traits!")
						return false
				elif comm.community_name == "CustomOutlierB":
					if not is_equal_approx(comm.productivity, 0.45) or not is_equal_approx(comm.aggressiveness, 0.95):
						printerr("Uniform flag overwrote CustomOutlierB's custom traits!")
						return false
			else:
				non_custom_count += 1
				if not is_equal_approx(comm.productivity, 2.35):
					printerr("Non-custom community productivity %.4f != uniform mean 2.35" % comm.productivity)
					return false
				if not is_equal_approx(comm.aggressiveness, 0.65):
					printerr("Non-custom community aggressiveness %.4f != uniform mean 0.65" % comm.aggressiveness)
					return false
				if not is_equal_approx(comm.payoff_horizon, 14.5):
					printerr("Non-custom community payoff_horizon %.4f != uniform mean 14.5" % comm.payoff_horizon)
					return false

				if first_non_custom_mil < 0.0:
					first_non_custom_mil = comm.militarism
				elif not is_equal_approx(comm.militarism, first_non_custom_mil):
					saw_militarism_variance = true

		if custom_count != 2 or non_custom_count != 12:
			printerr("Expected 2 custom and 12 non-custom communities, got %d and %d" % [custom_count, non_custom_count])
			return false
		if not saw_militarism_variance:
			printerr("Expected non-uniform trait (militarism) to still vary across non-custom communities!")
			return false

		sim.abandon_current_iteration()

	print("[PASS] Uniform trait tickbox enforces exact Mean on all non-custom communities while preserving custom communities.")
	return true


func _test_pacifist_never_attacks() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 555
	cfg.hex_count = 64
	cfg.requested_community_count = 10
	cfg.trait_distributions["aggressiveness"]["mean"] = 0.0
	cfg.trait_distributions["aggressiveness"]["uniform"] = true

	var sim := Simulation.new()
	sim.initialize_world(cfg)
	for _t in range(40):
		var rep: SimEvents.TurnReport = sim.step_turn()
		if not rep.raids.is_empty():
			printerr("Pacifist community initiated a raid!")
			return false
		for b_item in rep.battles:
			var b: SimEvents.BattleReport = b_item
			if b.original_owner_id != -1:
				printerr("Pacifist community attacked an owned tile!")
				return false

	print("[PASS] Pacifist communities (aggressiveness = 0.0) never attack owned tiles or raid.")
	return true


func _test_zero_tile_elimination() -> bool:
	# Set up 2 adjacent communities on a tiny 2-hex world where Community 0 conquers Community 1's only tile,
	# while Community 1 has high wealth (so Community 1 survives wealth damage, yet loses its last tile).
	var cfg := SimConfig.new()
	cfg.world_seed = 909
	cfg.hex_count = 2
	cfg.requested_community_count = 2
	cfg.water_ratio = 0.0
	cfg.mountain_ratio = 0.0

	var sim := Simulation.new()
	sim.initialize_world(cfg)
	if sim.communities.size() != 2:
		printerr("Expected 2 communities on 2 passable hexes")
		return false

	var c0: CommunityData = sim.communities[0]
	var c1: CommunityData = sim.communities[1]
	c0.wealth = 200.0
	c0.militarism = 5.0 # strength = 200 * (5.0 / 100) = 10.0
	c0.devastation = 1.0 # inflicts 10.0 damage on c1
	c0.pillage_effectiveness = 0.0
	c0.grabbiness = 1.0
	c0.aggressiveness = 1.0
	c0.raid_bias = 0.0 # always conquer when winnable
	c0.payoff_horizon = 20.0

	c1.wealth = 500.0 # survives 10.0 damage easily with >490 wealth!
	c1.militarism = 0.2 # strength = 500 * (0.2 / 100) = 1.0 (< 10.0, loses tile!)
	c1.grabbiness = 0.0
	c1.aggressiveness = 0.0

	var rep: SimEvents.TurnReport = sim.step_turn()
	if not rep.iteration_ended or rep.iteration_summary == null:
		printerr("Expected iteration 1 to end once Community 1 lost its only hex and was eliminated!")
		return false
	if rep.iteration_summary.winner_count != 1 or rep.iteration_summary.winner_names[0] != c0.community_name:
		printerr("Expected Community 0 as sole winner after Community 1 zero-tile elimination!")
		return false
	if sim.current_iteration != 2:
		printerr("Expected automatic transition to Iteration 2, got %d" % sim.current_iteration)
		return false

	print("[PASS] Zero-tile elimination and sole-survivor iteration transition verified.")
	return true


func _test_iterations_peaceful_end_and_epoch_means() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 4040
	cfg.hex_count = 16
	cfg.requested_community_count = 4
	cfg.water_ratio = 0.0
	cfg.mountain_ratio = 0.0
	cfg.peaceful_end_turns = 5
	# Make all communities pacifist (aggressiveness = 0.0) so once all 16 hexes are claimed,
	# 5 quiet turns elapse and all 4 communities become co-winners!
	cfg.trait_distributions["aggressiveness"]["mean"] = 0.0
	cfg.trait_distributions["aggressiveness"]["uniform"] = true
	cfg.trait_distributions["grabbiness"]["mean"] = 1.0
	cfg.trait_distributions["grabbiness"]["uniform"] = true

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)

	# Capture expected arithmetic mean of productivity across Iteration 1's 4 communities
	var expected_iter1_prod_sum: float = 0.0
	for c in sim.communities:
		expected_iter1_prod_sum += c.productivity
	var expected_iter1_prod_mean: float = expected_iter1_prod_sum / float(sim.communities.size())

	var completed_iters: int = 0
	for _step in range(120):
		var rep: SimEvents.TurnReport = sim.step_turn()
		if rep.iteration_ended:
			completed_iters += 1
			if completed_iters == 1:
				var s1: SimEvents.IterationSummary = rep.iteration_summary
				if s1.winner_count != 4:
					printerr("Expected 4 peaceful co-winners in Iteration 1, got %d" % s1.winner_count)
					return false
				var rec_prod: float = float(s1.winner_trait_means["productivity"])
				if absf(rec_prod - expected_iter1_prod_mean) > 1e-5:
					printerr("Iter 1 winner productivity mean %.5f != actual %.5f" % [rec_prod, expected_iter1_prod_mean])
					return false
			if completed_iters >= 3:
				break

	if completed_iters < 3 or sim.iteration_history.size() != 3:
		printerr("Expected 3 completed peaceful iterations, got %d" % sim.iteration_history.size())
		return false
	if sim.epoch_total_winners != 12:
		printerr("Expected 12 total winners across 3 peaceful 4-community iterations, got %d" % sim.epoch_total_winners)
		return false

	var epoch_means: Dictionary = sim.get_epoch_winner_trait_means()
	var manual_prod_sum: float = 0.0
	for rec_item in sim.iteration_history:
		var rec: SimEvents.IterationSummary = rec_item
		manual_prod_sum += float(rec.winner_trait_means["productivity"]) * float(rec.winner_count)
	var manual_epoch_prod: float = manual_prod_sum / float(sim.epoch_total_winners)
	if absf(float(epoch_means["productivity"]) - manual_epoch_prod) > 1e-5:
		printerr("Epoch winner productivity mean mismatch!")
		return false

	# Verify regeneration starts a brand-new epoch and resets iteration to 1
	sim.start_new_epoch(cfg)
	if sim.current_iteration != 1 or not sim.iteration_history.is_empty() or sim.epoch_total_winners != 0:
		printerr("start_new_epoch failed to reset iteration history and epoch accumulators!")
		return false

	print("[PASS] Multi-iteration peaceful_end_turns, winner trait means, epoch pooling, and epoch reset verified.")
	return true


func _test_manual_end_and_abandon_iteration() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 8080
	cfg.hex_count = 64
	cfg.requested_community_count = 6

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)
	sim.step_turn()
	sim.step_turn()

	var logs_before_abandon: int = sim.recent_logs.size()
	if logs_before_abandon == 0:
		printerr("Expected logs in Iteration 1 before abandon")
		return false

	# Abandon Iteration 1 -> should discard Iteration 1 from iteration_history & strip Iteration 1's logs
	sim.abandon_current_iteration()
	if sim.current_iteration != 2:
		printerr("Expected current_iteration == 2 after abandon, got %d" % sim.current_iteration)
		return false
	if not sim.iteration_history.is_empty() or sim.epoch_total_winners != 0:
		printerr("Abandoned iteration must not be recorded in iteration_history or epoch_total_winners!")
		return false
	for line in sim.recent_logs:
		if line.contains("Iter 1"):
			printerr("Abandoned Iteration 1 log line remained in recent_logs: %s" % line)
			return false

	# Now run 1 turn in Iteration 2 and click End Iteration (All Win)
	sim.step_turn()
	var alive_now: int = sim.alive_community_count()
	var rep: SimEvents.TurnReport = sim.end_current_iteration_all_win()
	if not rep.iteration_ended or rep.iteration_summary == null:
		printerr("end_current_iteration_all_win must report iteration_ended")
		return false
	if rep.iteration_summary.winner_count != alive_now:
		printerr("Expected %d winners on End Iteration (All Win), got %d" % [alive_now, rep.iteration_summary.winner_count])
		return false
	if sim.current_iteration != 3 or sim.iteration_history.size() != 1 or sim.epoch_total_winners != alive_now:
		printerr("Epoch state mismatch after End Iteration (All Win)!")
		return false

	print("[PASS] End Iteration (All Win) and Abandon Iteration verified.")
	return true


func _full_state_digest(sim: Simulation) -> String:
	## Covers everything step_back must restore, including fields outside compute_state_hash().
	var parts: Array = [
		sim.compute_state_hash(),
		sim.config.world_seed,
		sim.passable_tile_count,
		sim.spawned_community_count,
		sim.discarded_community_count,
		sim.epoch_winner_trait_sums,
		sim.epoch_custom_win_counts,
		sim.recent_logs,
		sim._current_iter_log_count,
		sim.last_turn_report.turn_number,
	]
	for tile in sim.grid.tiles:
		parts.append(tile.last_event_summary)
	var turn_log_summary: Array = []
	for group in sim.recent_log_turns:
		var g: Dictionary = group
		var summaries: Array = []
		for entry_item in g.get("entries", []):
			summaries.append((entry_item as SimEvents.LogEntry).summary)
		turn_log_summary.append([int(g["iteration"]), int(g["turn"]), String(g.get("summary", "")), summaries])
	parts.append(turn_log_summary)
	for comm in sim.communities:
		for prop in comm.get_property_list():
			if (int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
				parts.append(comm.get(prop["name"]))
	return var_to_str(parts).sha256_text()


func _test_step_back_restores_and_replays() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 2468
	cfg.hex_count = 200
	cfg.requested_community_count = 14

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)
	if sim.can_step_back() or sim.step_back():
		printerr("A fresh epoch must have no turn to step back to!")
		return false

	var digests: Array[String] = [_full_state_digest(sim)]
	for _t in range(80):
		sim.step_turn()
		digests.append(_full_state_digest(sim))
	for idx in range(79, -1, -1):
		if not sim.step_back() or _full_state_digest(sim) != digests[idx]:
			printerr("step_back did not restore the exact state of step %d!" % idx)
			return false
	for idx in range(1, 81):
		sim.step_turn()
		if _full_state_digest(sim) != digests[idx]:
			printerr("Replay after step_back diverged at step %d!" % idx)
			return false

	# Edits made before a turn come back with it; edits made after it are discarded.
	sim.start_new_epoch(cfg)
	sim.communities[0].productivity = 3.5
	sim.step_turn()
	sim.communities[0].productivity = 9.0
	sim.step_back()
	if not is_equal_approx(sim.communities[0].productivity, 3.5):
		printerr("Expected restored productivity 3.5, got %.2f" % sim.communities[0].productivity)
		return false

	print("[PASS] step_back restores exact state over 80 turns, replays identically, and restores trait edits.")
	return true


func _test_step_back_across_iterations_and_limits() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 1357
	cfg.hex_count = 36
	cfg.requested_community_count = 4
	cfg.water_ratio = 0.0
	cfg.mountain_ratio = 0.0
	cfg.peaceful_end_turns = 5
	cfg.trait_distributions["aggressiveness"]["mean"] = 0.0
	cfg.trait_distributions["aggressiveness"]["uniform"] = true
	cfg.create_random_custom_community(SimRng.new(5))

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)

	# Natural end, End Iteration (All Win), and Abandon Iteration must each be reversible.
	var before: String = _full_state_digest(sim)
	var ended: bool = false
	for _t in range(150):
		before = _full_state_digest(sim)
		if sim.step_turn().iteration_ended:
			ended = true
			break
	if not ended:
		printerr("Expected a natural peaceful iteration end within 150 turns!")
		return false
	if not sim.step_back() or _full_state_digest(sim) != before or sim.current_iteration != 1 or not sim.iteration_history.is_empty():
		printerr("step_back did not reverse a natural iteration end!")
		return false

	sim.end_current_iteration_all_win()
	if not sim.step_back() or _full_state_digest(sim) != before or sim.epoch_total_winners != 0:
		printerr("step_back did not reverse End Iteration (All Win)!")
		return false

	sim.abandon_current_iteration()
	# peaceful_end_turns is a live setting, so it must survive the rewind.
	sim.set_peaceful_end_turns(77)
	if not sim.step_back() or _full_state_digest(sim) != before:
		printerr("step_back did not reverse Abandon Iteration!")
		return false
	if sim.config.peaceful_end_turns != 77:
		printerr("step_back must keep the live peaceful_end_turns setting!")
		return false

	# History is capped, and a new epoch clears it.
	sim.start_new_epoch(cfg)
	for _t in range(Simulation.MAX_TURN_HISTORY + 15):
		sim.step_turn()
	var steps_back: int = 0
	while sim.step_back():
		steps_back += 1
	if steps_back != Simulation.MAX_TURN_HISTORY:
		printerr("Expected %d stored turns, got %d" % [Simulation.MAX_TURN_HISTORY, steps_back])
		return false
	sim.step_turn()
	sim.start_new_epoch(cfg)
	if sim.can_step_back():
		printerr("start_new_epoch must clear turn history!")
		return false

	print("[PASS] step_back across natural/manual/abandoned iteration ends, history cap, and epoch reset verified.")
	return true


func _test_display_formatting_and_collapsible_log() -> bool:
	# --- Value precision, thousand separators, and compact K readouts ---
	var cases: Array = [
		[1234.5678000000001, "1,234.5678"],
		[1000.0, "1,000"],
		[0.30000000000000004, "0.3"],
		[0.0, "0"],
		[-42.5, "-42.5"],
		[1234567.891, "1,234,567.891"],
	]
	for case in cases:
		var got: String = CommunityData.format_value_full(float(case[0]))
		if got != String(case[1]):
			printerr("format_value_full(%s) => '%s', expected '%s'" % [str(case[0]), got, str(case[1])])
			return false

	var readouts: Array = [
		[999.4, "999"],
		[999.6, "1.000K"],
		[1234.5678, "1.235K"],
		[2543000.0, "2543.000K"],
	]
	for case in readouts:
		var got_r: String = CommunityData.format_wealth_readout(float(case[0]))
		if got_r != String(case[1]):
			printerr("format_wealth_readout(%s) => '%s', expected '%s'" % [str(case[0]), got_r, str(case[1])])
			return false

	# --- Collapsible log structure: one group per turn, full-precision calculation lines ---
	var cfg := SimConfig.new()
	cfg.world_seed = 9091
	cfg.hex_count = 120
	cfg.requested_community_count = 10
	cfg.initial_wealth = 900.0

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)
	if sim.recent_log_turns.size() != 1:
		printerr("Expected the world-generation group to open a single log group")
		return false
	if int(sim.recent_log_turns[0]["turn"]) != 0:
		printerr("World generation must be logged under turn 0")
		return false

	var checked_calcs: int = 0
	for step in range(60):
		var rep: SimEvents.TurnReport = sim.step_turn()
		if rep.log_entries.size() != int(sim.recent_log_turns[sim.recent_log_turns.size() - 1]["entries"].size()):
			printerr("Report log_entries and the turn group disagree at step %d!" % step)
			return false
		if int(sim.recent_log_turns[sim.recent_log_turns.size() - 1]["turn"]) != sim.current_turn:
			printerr("Last log group is not the current turn at step %d!" % step)
			return false
		for entry_item in rep.log_entries:
			var entry: SimEvents.LogEntry = entry_item
			if entry.summary.is_empty():
				printerr("Empty log summary at step %d!" % step)
				return false
			if entry.summary.contains("\n"):
				printerr("Collapsed log line must be single-line: %s" % entry.summary)
				return false
			if entry.detail.is_empty():
				continue
			var has_calculation: bool = false
			for line in entry.detail.split("\n"):
				if line.contains(" = "):
					has_calculation = true
			if not has_calculation:
				printerr("Expanded detail has no calculation for: %s" % entry.summary)
				return false
			checked_calcs += 1

	if checked_calcs == 0:
		printerr("Expected at least one expanded calculation block over 60 turns!")
		return false
	if sim.recent_log_turns.size() > Simulation.MAX_STORED_LOG_TURNS:
		printerr("Log groups exceeded the %d cap" % Simulation.MAX_STORED_LOG_TURNS)
		return false

	# Abandoning an iteration must not leave that iteration's turns in the log.
	sim.abandon_current_iteration()
	for group in sim.recent_log_turns:
		var g: Dictionary = group
		if int(g["iteration"]) == 1:
			printerr("Abandoned iteration still present in recent_log_turns!")
			return false

	print("[PASS] Full-precision formatting, thousand separators, K readouts, and collapsible per-turn log verified.")
	return true


func _test_two_decimal_precision_and_turn_summary() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 777001
	cfg.hex_count = 36
	cfg.requested_community_count = 6
	cfg.water_ratio = 0.0
	cfg.mountain_ratio = 0.0
	cfg.initial_wealth = 900.0
	cfg.trait_distributions["grabbiness"]["mean"] = 1.0
	cfg.trait_distributions["grabbiness"]["uniform"] = true
	cfg.trait_distributions["aggressiveness"]["mean"] = 1.0
	cfg.trait_distributions["aggressiveness"]["uniform"] = true
	cfg.create_random_custom_community(SimRng.new(11))

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)

	var claim_entries_seen: int = 0
	var summary_seen: int = 0
	for step in range(60):
		var iteration_before: int = sim.current_iteration
		var rep: SimEvents.TurnReport = sim.step_turn()

		# Every log entry stays single-line when collapsed.
		for entry_item in rep.log_entries:
			var entry: SimEvents.LogEntry = entry_item
			if entry.summary.contains("\n"):
				printerr("Collapsed log line must be single-line: %s" % entry.summary)
				return false
			if entry.kind == "claim":
				claim_entries_seen += 1
				if not entry.summary.contains(" claims free hex("):
					printerr("Unexpected claim wording: %s" % entry.summary)
					return false
				if not entry.detail.is_empty():
					printerr("Claim entries must stay single-line rows")
					return false

		# Turn header summary counts the acting communities. When a turn ends the iteration the
		# newest group belongs to the next iteration, so the group is looked up by turn number.
		var group: Dictionary = {}
		for g_item in sim.recent_log_turns:
			var g_lookup: Dictionary = g_item
			if int(g_lookup["iteration"]) == iteration_before and int(g_lookup["turn"]) == rep.turn_number:
				group = g_lookup
				break
		if group.is_empty():
			printerr("No log group found for iteration %d turn %d" % [iteration_before, rep.turn_number])
			return false
		var summary: String = String(group.get("summary", ""))
		var acted: int = rep.expansion_count + rep.rest_count + rep.conquest_count + rep.raid_count
		if acted > 0 and summary.is_empty():
			printerr("Turn %d has %d acting communities but no header summary" % [step, acted])
			return false
		if rep.expansion_count > 0 and not summary.contains("%dxClaims" % rep.expansion_count):
			printerr("Header summary missing claims count: %s" % summary)
			return false
		if rep.conquest_count > 0 and not summary.contains("%dxAttacks" % rep.conquest_count):
			printerr("Header summary missing attacks count: %s" % summary)
			return false
		if rep.raid_count > 0 and not summary.contains("%dxRaids" % rep.raid_count):
			printerr("Header summary missing raids count: %s" % summary)
			return false
		if rep.rest_count > 0 and not summary.contains("%dxRests" % rep.rest_count):
			printerr("Header summary missing rests count: %s" % summary)
			return false
		if not summary.is_empty():
			summary_seen += 1

		# Wealth, growth, strength and traits are all stored cent-precise.
		for comm in sim.communities:
			var checks: Array = [comm.wealth, comm.wealth_growth, comm.strength, comm.snapshot_wealth, comm.snapshot_strength]
			for t_key in SimConfig.TRAIT_KEYS:
				checks.append(float(comm.get(t_key)))
			for v in checks:
				var f: float = float(v)
				if not is_equal_approx(f, snappedf(f, 0.01)):
					printerr("Value %.6f is not cent-precise at step %d!" % [f, step])
					return false

	if claim_entries_seen == 0:
		printerr("Expected per-claim log lines over 60 turns!")
		return false
	if summary_seen == 0:
		printerr("Expected turn header summaries over 60 turns!")
		return false

	# Sampled and custom traits are cent-precise too.
	var rng := SimRng.new(31337)
	for t_key in SimConfig.TRAIT_KEYS:
		for _i in range(50):
			var sampled: float = cfg.sample_trait(t_key, rng)
			if not is_equal_approx(sampled, snappedf(sampled, 0.01)):
				printerr("Sampled trait %s is not cent-precise: %.6f" % [t_key, sampled])
				return false
	for spec_item in cfg.custom_communities:
		var spec: CustomCommunitySpec = spec_item
		for t_key in SimConfig.TRAIT_KEYS:
			var sv: float = float(spec.get(t_key))
			if not is_equal_approx(sv, snappedf(sv, 0.01)):
				printerr("Custom trait %s is not cent-precise: %.6f" % [t_key, sv])
				return false

	print("[PASS] Cent-precise wealth/growth/strength/traits, per-claim log lines, and turn header summaries verified.")
	return true


func _test_devastation_below_one_reduces_all_combat_damage() -> bool:
	# 3-hex linear/triangle world where Attacker A (dev 0.5) and Attacker B (dev 2.0) both attack Defender D (dev 0.4).
	# Expected damage:
	# - D takes A.str * 0.5 + B.str * 2.0 (full devastation on D's homeland)
	# - A takes D.str * 0.4 + B.str * 1.0 (D's dev < 1 reduces damage; B's dev > 1 has no bonus against A)
	# - B takes D.str * 0.4 + A.str * 0.5 (D's dev < 1 and A's dev < 1 both reduce damage)
	var cfg := SimConfig.new()
	cfg.world_seed = 4242
	cfg.hex_count = 3
	cfg.requested_community_count = 3
	cfg.water_ratio = 0.0
	cfg.mountain_ratio = 0.0

	var sim := Simulation.new()
	sim.initialize_world(cfg)
	if sim.communities.size() != 3:
		printerr("Expected 3 communities on 3-hex world")
		return false

	# Ensure all 3 hexes are mutually adjacent (pick a 3-way triangle in a 4-hex 2x2 grid)
	var cfg_hexes: int = 4
	cfg.hex_count = cfg_hexes
	sim.initialize_world(cfg)
	var t0: int = -1
	var t1: int = -1
	var t2: int = -1
	for i in range(sim.grid.total_hexes):
		var ni: PackedInt32Array = sim.grid.get_neighbors(i)
		for a_idx in range(ni.size()):
			for b_idx in range(a_idx + 1, ni.size()):
				var ca: int = ni[a_idx]
				var cb: int = ni[b_idx]
				if sim.grid.get_neighbors(ca).has(cb):
					t0 = i
					t1 = ca
					t2 = cb
					break
			if t0 != -1:
				break
		if t0 != -1:
			break
	if t0 == -1:
		printerr("Could not find a 3-hex triangle in 4-hex grid!")
		return false

	# Clear ownership and place Defender D on t0, Attacker A on t1, Attacker B on t2
	for tile in sim.grid.tiles:
		tile.owner_id = -1
	for c in sim.communities:
		c.owned_tile_ids.clear()
		c.alive = false
	var d_comm: CommunityData = sim.communities[0]
	var a_comm: CommunityData = sim.communities[1]
	var b_comm: CommunityData = sim.communities[2]
	d_comm.alive = true
	a_comm.alive = true
	b_comm.alive = true
	d_comm.owned_tile_ids = [t0]
	a_comm.owned_tile_ids = [t1]
	b_comm.owned_tile_ids = [t2]
	sim.grid.tiles[t0].owner_id = d_comm.id
	sim.grid.tiles[t1].owner_id = a_comm.id
	sim.grid.tiles[t2].owner_id = b_comm.id
	sim.grid.tiles[t0].resource = 5
	# Also give the 4th hex (if any) to D so A & B only target t0 as a rival tile
	for tile in sim.grid.tiles:
		if tile.owner_id == -1:
			tile.owner_id = d_comm.id
			d_comm.owned_tile_ids.append(tile.id)
			tile.resource = 1

	# Give high wealth & zero productivity so growth = 0 and everyone survives cleanly
	d_comm.wealth = 1000.0
	d_comm.productivity = 0.0
	d_comm.militarism = 1.0 # str = 10.0
	d_comm.devastation = 0.4 # < 1 -> deals 4.0 to everyone it combats
	d_comm.grabbiness = 0.0
	d_comm.aggressiveness = 0.0

	a_comm.wealth = 2000.0
	a_comm.productivity = 0.0
	a_comm.militarism = 1.0 # str = 20.0
	a_comm.devastation = 0.5 # < 1 -> deals 10.0 to BOTH D and B
	a_comm.grabbiness = 1.0
	a_comm.aggressiveness = 1.0
	a_comm.raid_bias = 0.0
	a_comm.pillage_effectiveness = 0.0
	a_comm.payoff_horizon = 50.0

	b_comm.wealth = 2000.0
	b_comm.productivity = 0.0
	b_comm.militarism = 1.0 # str = 20.0
	b_comm.devastation = 2.0 # > 1 -> deals 40.0 to D, capped at 20.0 to A
	b_comm.grabbiness = 1.0
	b_comm.aggressiveness = 1.0
	b_comm.raid_bias = 0.0
	b_comm.pillage_effectiveness = 0.0
	b_comm.payoff_horizon = 50.0

	var rep: SimEvents.TurnReport = sim.step_turn()
	if rep.battles.size() != 1:
		printerr("Expected 1 contested battle on D's hex, got %d" % rep.battles.size())
		return false
	var b_rep: SimEvents.BattleReport = rep.battles[0]
	var dmg_d: float = float(b_rep.raw_damage_by_community.get(d_comm.id, -1.0))
	var dmg_a: float = float(b_rep.raw_damage_by_community.get(a_comm.id, -1.0))
	var dmg_b: float = float(b_rep.raw_damage_by_community.get(b_comm.id, -1.0))

	if not is_equal_approx(dmg_d, 50.0):
		printerr("Expected D to take 50.0 (10.0 + 40.0), got %.2f" % dmg_d)
		return false
	if not is_equal_approx(dmg_a, 24.0):
		printerr("Expected A to take 24.0 (D 4.0 + B 20.0), got %.2f" % dmg_a)
		return false
	if not is_equal_approx(dmg_b, 14.0):
		printerr("Expected B to take 14.0 (D 4.0 + A 10.0), got %.2f" % dmg_b)
		return false

	print("[PASS] Devastation < 1.0 reduces damage to all combat opponents while > 1.0 applies only to defenders.")
	return true


func _test_custom_communities_replacement() -> bool:
	var cfg := SimConfig.new()
	cfg.world_seed = 31415
	cfg.hex_count = 120
	cfg.requested_community_count = 10
	cfg.water_ratio = 0.05
	cfg.mountain_ratio = 0.05

	var sim := Simulation.new()
	sim.start_new_epoch(cfg)

	# Adding custom community to cfg mid-epoch must NOT affect the live epoch's subsequent iterations!
	var ui_rng := SimRng.new(777)
	var c_solo: CustomCommunitySpec = cfg.create_random_custom_community(ui_rng)
	c_solo.community_name = "CustomAlpha"
	c_solo.productivity = 25.0 # Uncapped high value > 10.0
	c_solo.aggressiveness = 0.55 # 0.05-step value (must NOT be rounded to 0.6!)
	sim.abandon_current_iteration() # Moves live epoch to Iteration 2
	for c in sim.communities:
		if c.is_custom or c.community_name == "CustomAlpha":
			printerr("Custom community leaked into live epoch before Generate New Epoch / start_new_epoch!")
			return false

	# Now start a NEW epoch with 1 custom community -> 1 community replaced in every iteration
	sim.start_new_epoch(cfg)
	for _iter_chk in range(3):
		var custom_found: int = 0
		for c in sim.communities:
			if c.is_custom:
				custom_found += 1
				if c.community_name != "CustomAlpha" or not is_equal_approx(c.productivity, 25.0) or not is_equal_approx(c.aggressiveness, 0.55):
					printerr("Replaced custom community traits did not match CustomAlpha (prod=%.2f, aggr=%.2f)!" % [c.productivity, c.aggressiveness])
					return false
		if custom_found != 1:
			printerr("Expected exactly 1 custom community in iteration, found %d" % custom_found)
			return false
		sim.abandon_current_iteration()

	# Now add 12 MORE custom communities (total 13 custom communities) for a 10-community epoch:
	# First 10 (oldest: index 0..9) must be present, newest 3 (index 10..12) excluded.
	cfg.custom_communities.clear()
	for idx in range(13):
		var spec: CustomCommunitySpec = cfg.create_random_custom_community(ui_rng)
		spec.community_name = "OrderedCustom_%d" % idx

	sim.start_new_epoch(cfg)
	if sim.communities.size() != 10:
		printerr("Expected 10 communities in epoch, got %d" % sim.communities.size())
		return false

	var present_names: Dictionary = {}
	for c in sim.communities:
		if not c.is_custom:
			printerr("Expected all 10 communities to be custom when 13 custom specs exist!")
			return false
		present_names[c.community_name] = true

	for expected_idx in range(10):
		var exp_name: String = "OrderedCustom_%d" % expected_idx
		if not present_names.has(exp_name):
			printerr("Missing oldest custom community %s!" % exp_name)
			return false
	for excluded_idx in range(10, 13):
		var exc_name: String = "OrderedCustom_%d" % excluded_idx
		if present_names.has(exc_name):
			printerr("Newest surplus custom community %s should not have been placed!" % exc_name)
			return false

	# Verify duplicate_custom_community_by_uid creates exact trait copy with new unique name and color
	var src: CustomCommunitySpec = cfg.custom_communities[0]
	src.productivity = 1.77
	src.militarism = 3.25
	var dup: CustomCommunitySpec = cfg.duplicate_custom_community_by_uid(src.uid, ui_rng)
	if dup == null or dup.uid == src.uid or dup.community_name == src.community_name:
		printerr("Duplicated custom community must have a new unique uid and name!")
		return false
	if not is_equal_approx(dup.productivity, 1.77) or not is_equal_approx(dup.militarism, 3.25):
		printerr("Duplicated custom community did not copy traits exactly!")
		return false
	if dup.color == src.color:
		printerr("Duplicated custom community should receive a new color!")
		return false

	# Verify custom community win-rate tracking across completed and abandoned iterations
	var wr_cfg := SimConfig.new()
	wr_cfg.world_seed = 777111
	wr_cfg.hex_count = 36
	wr_cfg.requested_community_count = 4
	wr_cfg.water_ratio = 0.0
	wr_cfg.mountain_ratio = 0.0
	var wr_c1: CustomCommunitySpec = wr_cfg.create_random_custom_community(ui_rng)
	wr_c1.community_name = "WinRateA"
	var wr_c2: CustomCommunitySpec = wr_cfg.create_random_custom_community(ui_rng)
	wr_c2.community_name = "WinRateB"

	var wr_sim := Simulation.new()
	wr_sim.start_new_epoch(wr_cfg)
	# Iter 1: End All Win -> both custom communities win (1/1, 100%)
	wr_sim.end_current_iteration_all_win()
	# Iter 2: Eliminate WinRateB manually before End All Win -> WinRateA 2/2 (100%), WinRateB 1/2 (50%)
	for c in wr_sim.communities:
		if c.is_custom and c.custom_uid == wr_c2.uid:
			c.alive = false
	wr_sim.end_current_iteration_all_win()
	# Iter 3: Abandon -> must NOT increment total iterations or win counts
	wr_sim.abandon_current_iteration()

	var rates: Array = wr_sim.get_epoch_custom_win_rates()
	if rates.size() != 2:
		printerr("Expected 2 custom community win rate entries, got %d" % rates.size())
		return false
	if int(rates[0]["wins"]) != 2 or int(rates[0]["total_iterations"]) != 2 or not is_equal_approx(float(rates[0]["win_pct"]), 100.0):
		printerr("Unexpected win rate for WinRateA: %s" % str(rates[0]))
		return false
	if int(rates[1]["wins"]) != 1 or int(rates[1]["total_iterations"]) != 2 or not is_equal_approx(float(rates[1]["win_pct"]), 50.0):
		printerr("Unexpected win rate for WinRateB: %s" % str(rates[1]))
		return false

	print("[PASS] Custom communities next-epoch queuing, oldest-first replacement (1/10, 13/10), Duplicate, and Epoch Win Rate verified.")
	return true
