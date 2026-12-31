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


func duplicate_community() -> CommunityData:
	## Exact, independent copy of identity, runtime state, and traits (used by turn-history snapshots).
	var copy := CommunityData.new(id, community_name, color)
	copy.is_custom = is_custom
	copy.custom_uid = custom_uid
	copy.alive = alive
	copy.eliminated_on_turn = eliminated_on_turn
	copy.wealth = wealth
	copy.wealth_growth = wealth_growth
	copy.strength = strength
	copy.snapshot_wealth = snapshot_wealth
	copy.snapshot_strength = snapshot_strength
	copy.owned_tile_ids = owned_tile_ids.duplicate()
	copy.productivity = productivity
	copy.militarism = militarism
	copy.aggressiveness = aggressiveness
	copy.devastation = devastation
	copy.raid_bias = raid_bias
	copy.raiding_mobility = raiding_mobility
	copy.pillage_effectiveness = pillage_effectiveness
	copy.grabbiness = grabbiness
	copy.payoff_horizon = payoff_horizon
	copy.last_action_type = last_action_type
	copy.last_decision_trace = last_decision_trace
	return copy


## Display-only helpers. Static so the simulation, HUD, and tools can all use them.

## Everything money-shaped is stored at two decimals: wealth, growth, strength, and every trait.
const VALUE_STEP: float = 0.01


static func snap_value(value: float) -> float:
	## Cent-precise money / strength / trait value.
	return snappedf(value, VALUE_STEP)


func snap_traits() -> void:
	## Keeps the nine traits exactly at the two decimals the UI shows.
	for t_key in SimConfig.TRAIT_KEYS:
		set(t_key, CommunityData.snap_value(float(get(t_key))))

## Every decimal the value actually carries, with thousand separators and float noise trimmed:
##   1234.5678000000001 -> "1,234.5678" | 1000.0 -> "1,000" | 0.30000000000000004 -> "0.3"
static func format_value_full(value: float) -> String:
	var text: String = "%f" % value
	if text.contains("."):
		text = text.rstrip("0")
		if text.ends_with("."):
			text = text.substr(0, text.length() - 1)
	if text.is_empty() or text == "-" or text == "-0":
		text = "0"
	return _insert_thousand_separators(text)


## Compact leaderboard form: whole numbers below 1000, thousands with 3 decimals at/above 1000.
## 999.4 -> "999" | 999.6 -> "1.000K" | 2543000.0 -> "2543.000K"
static func format_wealth_readout(value: float) -> String:
	if absf(roundf(value)) < 1000.0:
		return "%d" % int(roundf(value))
	return "%.3fK" % (value / 1000.0)


static func _insert_thousand_separators(number_text: String) -> String:
	var negative: bool = number_text.begins_with("-")
	var body: String = number_text.substr(1) if negative else number_text
	var dot_idx: int = body.find(".")
	var int_part: String = body if dot_idx == -1 else body.substr(0, dot_idx)
	var rest: String = "" if dot_idx == -1 else body.substr(dot_idx)
	var grouped: String = ""
	for i in range(int_part.length()):
		if i > 0 and (int_part.length() - i) % 3 == 0:
			grouped += ","
		grouped += int_part[i]
	return ("-" + grouped + rest) if negative else (grouped + rest)


func total_tile_resources(tiles: Array[HexTileData]) -> int:
	var sum_res: int = 0
	for tid in owned_tile_ids:
		sum_res += tiles[tid].resource
	return sum_res
