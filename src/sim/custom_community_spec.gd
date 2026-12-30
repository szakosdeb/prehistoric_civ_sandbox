class_name CustomCommunitySpec
extends RefCounted

## Predetermined custom community definition queued for next epoch generation.

var uid: int = 0
var community_name: String = "Custom Community"
var color: Color = Color(0.82, 0.52, 0.24, 1.0)

var productivity: float = 1.0
var militarism: float = 1.0
var aggressiveness: float = 0.5
var devastation: float = 1.2
var raid_bias: float = 0.3
var raiding_mobility: float = 0.2
var pillage_effectiveness: float = 0.2
var grabbiness: float = 0.7
var payoff_horizon: float = 10.0


func duplicate_spec() -> CustomCommunitySpec:
	var copy := CustomCommunitySpec.new()
	copy.uid = uid
	copy.community_name = community_name
	copy.color = color
	copy.productivity = productivity
	copy.militarism = militarism
	copy.aggressiveness = aggressiveness
	copy.devastation = devastation
	copy.raid_bias = raid_bias
	copy.raiding_mobility = raiding_mobility
	copy.pillage_effectiveness = pillage_effectiveness
	copy.grabbiness = grabbiness
	copy.payoff_horizon = payoff_horizon
	return copy
