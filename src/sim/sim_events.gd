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
	var summary: String = ""


class RaidReport extends RefCounted:
	var attacker_id: int = -1
	var defender_id: int = -1
	var attacker_damage: float = 0.0
	var defender_damage: float = 0.0
	var loot_transferred: float = 0.0
	var summary: String = ""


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
	var log_lines: Array[String] = []
	var iteration_ended: bool = false
	var iteration_summary: IterationSummary = null
