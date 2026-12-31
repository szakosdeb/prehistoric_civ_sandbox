class_name SimConfig
extends RefCounted

## Central configuration for world generation, simulation constants, and community trait distributions.

const MAX_HEX_COUNT: int = 864
const TRAIT_STEP: float = 0.05

# World & generation parameters
var world_seed: int = 100000
var hex_count: int = 864
var requested_community_count: int = 12
var water_ratio: float = 0.16
var mountain_ratio: float = 0.14
var initial_wealth: float = 10.0

# Behavioral & decision parameters
var peaceful_end_turns: int = 25
var k_econ: float = 0.5
var spite_raid_threshold: float = 0.7
var max_spite_loss_ratio: float = 0.35

# Ordered trait keys for deterministic sampling and UI generation
const TRAIT_KEYS: Array[String] = [
	"productivity",
	"militarism",
	"aggressiveness",
	"devastation",
	"raid_bias",
	"raiding_mobility",
	"pillage_effectiveness",
	"grabbiness",
	"payoff_horizon",
]

# Each entry:
# {
#   "name": String,          # Clean full name
#   "short": String,         # Compact 4-5 char label for 3-col cards
#   "label": String,         # Consistent New Epoch label with "(min 0, max 1)" or "(min 0, uncapped)"
#   "tooltip": String,       # Role & formula explanation
#   "capped_right": bool,    # false => [0, inf), true => [0, 1]
#   "mean": float,
#   "spread": float,
#   "uniform": bool,         # true => all non-customized communities receive exact mean
# }
var trait_distributions: Dictionary = {}

# Predetermined custom communities (ordered oldest -> newest) applied when starting a new epoch.
var custom_communities: Array = [] # Array of CustomCommunitySpec
var _next_custom_uid: int = 1


func _init() -> void:
	reset_defaults()


func reset_defaults() -> void:
	world_seed = 100000
	hex_count = 864
	requested_community_count = 12
	water_ratio = 0.16
	mountain_ratio = 0.14
	initial_wealth = 10.0
	peaceful_end_turns = 25
	k_econ = 0.5
	spite_raid_threshold = 0.7
	max_spite_loss_ratio = 0.35

	trait_distributions = {
		"productivity": {
			"name": "Productivity",
			"short": "Prod",
			"label": "Productivity (min 0, uncapped)",
			"tooltip": "Resource extraction efficiency: wealthGrowth = sum(owned tile resources) * productivity.",
			"capped_right": false,
			"mean": 1.0,
			"spread": 0.35,
			"uniform": false,
		},
		"militarism": {
			"name": "Militarism",
			"short": "Mil",
			"label": "Militarism (min 0, uncapped)",
			"tooltip": "Wealth-to-strength conversion (divided by 100 in calculations: strength = wealth * militarism / 100).",
			"capped_right": false,
			"mean": 1.0,
			"spread": 0.35,
			"uniform": false,
		},
		"aggressiveness": {
			"name": "Aggressiveness",
			"short": "Aggr",
			"label": "Aggressiveness (min 0, max 1)",
			"tooltip": "Multiplier on Grabbiness to attack vs. stay peaceful (0 = Pacifist, 1 = Berserker).",
			"capped_right": true,
			"mean": 0.5,
			"spread": 0.25,
			"uniform": false,
		},
		"devastation": {
			"name": "Devastation",
			"short": "Dev",
			"label": "Devastation (min 0, uncapped)",
			"tooltip": "Multiplier on Str, showing how destructive or humane a community is. Values under 1 are humane and always apply. Values above 1 only apply to tile owners defenders (shows devastation of homeland).",
			"capped_right": false,
			"mean": 1.2,
			"spread": 0.35,
			"uniform": false,
		},
		"raid_bias": {
			"name": "Raid Bias",
			"short": "RBias",
			"label": "Raid Bias (min 0, max 1)",
			"tooltip": "Baseline preference for raiding rather than conquering when both are viable.",
			"capped_right": true,
			"mean": 0.3,
			"spread": 0.20,
			"uniform": false,
		},
		"raiding_mobility": {
			"name": "Raiding Mobility",
			"short": "RMob",
			"label": "Raiding Mobility (min 0, max 1)",
			"tooltip": "Elusiveness of raiding parties; reduces retaliation damage suffered during raids by (1 - raiding_mobility).",
			"capped_right": true,
			"mean": 0.2,
			"spread": 0.15,
			"uniform": false,
		},
		"pillage_effectiveness": {
			"name": "Pillage Effectiveness",
			"short": "Pill",
			"label": "Pillage Effectiveness (min 0, max 1)",
			"tooltip": "Loot extraction multiplier (strength * pillage_effectiveness) during conquests and raids.",
			"capped_right": true,
			"mean": 0.2,
			"spread": 0.15,
			"uniform": false,
		},
		"grabbiness": {
			"name": "Grabbiness",
			"short": "Grab",
			"label": "Grabbiness (min 0, max 1)",
			"tooltip": "Per-turn probability of attempting expansion or offensive action.",
			"capped_right": true,
			"mean": 0.7,
			"spread": 0.20,
			"uniform": false,
		},
		"payoff_horizon": {
			"name": "Payoff Horizon",
			"short": "Horiz",
			"label": "Payoff Horizon (min 0, uncapped)",
			"tooltip": "Future turns of tile resource yield weighed when scoring conquest net economic gain.",
			"capped_right": false,
			"mean": 10.0,
			"spread": 3.5,
			"uniform": false,
		},
	}


func clamp_trait_value(trait_key: String, val: float) -> float:
	var cfg: Dictionary = trait_distributions[trait_key]
	var out: float = maxf(0.0, val)
	if bool(cfg.get("capped_right", false)):
		out = minf(1.0, out)
	# Traits are stored cent-precise so the value used always matches the two decimals shown.
	return CommunityData.snap_value(out)


func sanitize() -> void:
	hex_count = clampi(hex_count, 1, MAX_HEX_COUNT)
	requested_community_count = maxi(1, requested_community_count)
	water_ratio = clampf(water_ratio, 0.0, 0.90)
	mountain_ratio = clampf(mountain_ratio, 0.0, 0.90)
	if water_ratio + mountain_ratio > 0.95:
		var scale_down: float = 0.95 / (water_ratio + mountain_ratio)
		water_ratio *= scale_down
		mountain_ratio *= scale_down
	initial_wealth = maxf(0.1, initial_wealth)
	peaceful_end_turns = maxi(1, peaceful_end_turns)
	k_econ = clampf(k_econ, 0.0, 5.0)
	spite_raid_threshold = clampf(spite_raid_threshold, 0.0, 0.99)
	max_spite_loss_ratio = clampf(max_spite_loss_ratio, 0.01, 1.0)

	for t_key in TRAIT_KEYS:
		var d: Dictionary = trait_distributions[t_key]
		d["mean"] = clamp_trait_value(t_key, float(d["mean"]))
		d["spread"] = maxf(0.0, float(d["spread"]))
		d["uniform"] = bool(d.get("uniform", false))

	for item in custom_communities:
		var spec: CustomCommunitySpec = item
		for t_key in TRAIT_KEYS:
			spec.set(t_key, clamp_trait_value(t_key, float(spec.get(t_key))))


func sample_trait(trait_key: String, rng: SimRng) -> float:
	var cfg: Dictionary = trait_distributions[trait_key]
	var capped_right: bool = bool(cfg.get("capped_right", false))
	var mean_val: float = clamp_trait_value(trait_key, float(cfg["mean"]))
	if bool(cfg.get("uniform", false)):
		return mean_val
	var spread_val: float = maxf(0.0, float(cfg["spread"]))
	return CommunityData.snap_value(rng.sample_clamped_normal(mean_val, spread_val, 0.0, capped_right, 1.0))


func duplicate_config() -> SimConfig:
	var copy := SimConfig.new()
	copy.world_seed = world_seed
	copy.hex_count = hex_count
	copy.requested_community_count = requested_community_count
	copy.water_ratio = water_ratio
	copy.mountain_ratio = mountain_ratio
	copy.initial_wealth = initial_wealth
	copy.peaceful_end_turns = peaceful_end_turns
	copy.k_econ = k_econ
	copy.spite_raid_threshold = spite_raid_threshold
	copy.max_spite_loss_ratio = max_spite_loss_ratio
	copy._next_custom_uid = _next_custom_uid
	copy.trait_distributions = {}
	for key in TRAIT_KEYS:
		var src_dict: Dictionary = trait_distributions[key]
		copy.trait_distributions[key] = src_dict.duplicate(true)
	copy.custom_communities = []
	for spec_item in custom_communities:
		var spec: CustomCommunitySpec = spec_item
		copy.custom_communities.append(spec.duplicate_spec())
	return copy


func create_random_custom_community(ui_rng: SimRng) -> CustomCommunitySpec:
	## Creates and appends a custom community rolled from the default distribution stats,
	## snapped cleanly to TRAIT_STEP (0.05) with a randomly generated prehistoric community name and color.
	var default_ref := SimConfig.new()
	var spec := CustomCommunitySpec.new()
	spec.uid = _next_custom_uid
	_next_custom_uid += 1

	var existing_names: Dictionary = {}
	for item in custom_communities:
		var existing: CustomCommunitySpec = item
		existing_names[existing.community_name] = true

	spec.community_name = WorldGenerator.generate_unique_community_name(custom_communities.size(), existing_names, ui_rng)
	spec.color = WorldGenerator.generate_community_color(custom_communities.size(), ui_rng.next_float())

	for t_key in TRAIT_KEYS:
		var cfg_d: Dictionary = trait_distributions[t_key]
		if bool(cfg_d.get("uniform", false)):
			spec.set(t_key, clamp_trait_value(t_key, float(cfg_d["mean"])))
		else:
			var rolled: float = snappedf(default_ref.sample_trait(t_key, ui_rng), TRAIT_STEP)
			spec.set(t_key, default_ref.clamp_trait_value(t_key, rolled))

	custom_communities.append(spec)
	return spec


func duplicate_custom_community_by_uid(target_uid: int, ui_rng: SimRng) -> CustomCommunitySpec:
	## Creates an exact copy of the matching custom community with a new unique random name and color.
	var source: CustomCommunitySpec = null
	for item in custom_communities:
		var existing: CustomCommunitySpec = item
		if existing.uid == target_uid:
			source = existing
			break
	if source == null:
		return null

	var existing_names: Dictionary = {}
	for item in custom_communities:
		var existing: CustomCommunitySpec = item
		existing_names[existing.community_name] = true

	var copy: CustomCommunitySpec = source.duplicate_spec()
	copy.uid = _next_custom_uid
	_next_custom_uid += 1
	copy.community_name = WorldGenerator.generate_unique_community_name(custom_communities.size(), existing_names, ui_rng)
	copy.color = WorldGenerator.generate_community_color(custom_communities.size(), ui_rng.next_float())

	custom_communities.append(copy)
	return copy


func remove_custom_community_by_uid(target_uid: int) -> void:
	for idx in range(custom_communities.size()):
		var spec: CustomCommunitySpec = custom_communities[idx]
		if spec.uid == target_uid:
			custom_communities.remove_at(idx)
			return
