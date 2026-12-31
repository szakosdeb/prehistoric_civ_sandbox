class_name SimEvents
extends RefCounted

## Structured turn action and resolution records for UI logs, tooltips, and map highlights.

enum ActionKind {
	NONE = 0,
	CLAIM = 1,
	CONQUER = 2,
	RAID = 3,
}


class IntendedAction extends RefCounted:
	var actor_id: int = -1
	var kind: int = ActionKind.NONE
	var target_tile_id: int = -1
	var target_community_id: int = -1
	var expected_gain: float = 0.0
	var trace: String = ""


class BattleReport extends RefCounted:
	var tile_id: int = -1
	var original_owner_id: int = -1
	var attacker_ids: Array[int] = []
	var winner_id: int = -1
	var ownership_changed: bool = false
	var is_uncontested_claim: bool = false
	var damage_by_community: Dictionary = {} # community_id -> float
	var loot_transferred: float = 0.0
	# Exact resolution inputs used by the detailed intra-iteration logs
	var raw_damage_by_community: Dictionary = {}
	var attacker_strengths: Dictionary = {}
	var attacker_wealths: Dictionary = {}
	var attacker_devastations: Dictionary = {}
	var defender_snapshot_wealth: float = 0.0
	var defender_devastation: float = 1.0
	var raw_loot_demand: float = 0.0
	var loot_scale_factor: float = 1.0
	var summary: String = ""
	var detail: String = ""


class RaidReport extends RefCounted:
	var attacker_id: int = -1
	var defender_id: int = -1
	var attacker_damage: float = 0.0
	var defender_damage: float = 0.0
	var loot_transferred: float = 0.0
	# Raw resolution inputs used by the detailed intra-iteration logs
	var attacker_snapshot_strength: float = 0.0
	var defender_snapshot_strength: float = 0.0
	var raiding_mobility: float = 0.0
	var devastation: float = 0.0
	var defender_devastation: float = 1.0
	var pillage_effectiveness: float = 0.0
	var defender_snapshot_wealth: float = 0.0
	var raw_loot_demand: float = 0.0
	var loot_scale_factor: float = 1.0
	var summary: String = ""
	var detail: String = ""


class LogEntry extends RefCounted:
	## One event in the intra-iteration log: `summary` is the collapsed one-liner,
	## `detail` is the expanded multi-line calculation block (empty for single-line events).
	var kind: String = "" # "system" | "claim" | "combat" | "raid" | "elimination" | "iteration"
	var summary: String = ""
	var detail: String = ""
	var iteration: int = 1
	var turn: int = 0


class IterationSummary extends RefCounted:
	var iteration_number: int = 1
	var iteration_seed: int = 0
	var end_turn: int = 0
	var end_reason: String = ""
	var winner_count: int = 0
	var winner_names: Array[String] = []
	var winner_trait_means: Dictionary = {} # trait_key -> float


class TurnReport extends RefCounted:
	var turn_number: int = 0
	var claims_count: int = 0
	var battles: Array = [] # Array of BattleReport
	var raids: Array = []   # Array of RaidReport
	var eliminated_ids: Array[int] = []
	# Per-community action counts used by the collapsible log turn header
	var expansion_count: int = 0
	var rest_count: int = 0
	var conquest_count: int = 0
	var raid_count: int = 0
	var log_lines: Array[String] = [] # flat text stream (also stored in simulation.recent_logs)
	var log_entries: Array = [] # Array of LogEntry, grouped by turn for the collapsible log view
	var iteration_ended: bool = false
	var iteration_summary: IterationSummary = null
