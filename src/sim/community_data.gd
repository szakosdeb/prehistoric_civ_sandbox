class_name CommunityData
extends RefCounted

## Represents an autonomous prehistoric community (30-150 people) and all its traits and runtime state.

var id: int = 0
var community_name: String = ""
var color: Color = Color.WHITE
var is_custom: bool = false
var custom_uid: int = -1
var alive: bool = true
var eliminated_on_turn: int = -1

# Economic & military runtime state
var wealth: float = 10.0
var wealth_growth: float = 0.0
var strength: float = 0.0
var snapshot_wealth: float = 10.0
var snapshot_strength: float = 0.0
var owned_tile_ids: Array[int] = []

# Behavioral, economic, and military traits
var productivity: float = 1.0
var militarism: float = 1.0
var aggressiveness: float = 0.5
var devastation: float = 1.2
var raid_bias: float = 0.3
var raiding_mobility: float = 0.2
var pillage_effectiveness: float = 0.2
var grabbiness: float = 0.7
var payoff_horizon: float = 10.0

# Inspection & debug trace from the latest turn
var last_action_type: String = "SPAWNED"
var last_decision_trace: String = "Initial community placement."


func _init(community_id: int = 0, initial_name: String = "", community_color: Color = Color.WHITE) -> void:
	id = community_id
	community_name = initial_name
	color = community_color


func total_tile_resources(tiles: Array[HexTileData]) -> int:
	var sum_res: int = 0
	for tid in owned_tile_ids:
		sum_res += tiles[tid].resource
	return sum_res
