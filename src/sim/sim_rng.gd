class_name SimRng
extends RefCounted

## Pure-GDScript 64-bit SplitMix64 deterministic PRNG and clamped Normal sampler.
## Avoids engine-version RNG drift across platforms and Godot releases.

var _state: int = 1


func _init(rng_seed: int = 1) -> void:
	init_seed(rng_seed)


func init_seed(rng_seed: int) -> void:
	# Mix initial seed so 0 and small integers start with high entropy.
	_state = rng_seed ^ -7046029254386353131
	if _state == 0:
		_state = -7046029254386353131
	next_u63()


func get_state() -> int:
	return _state


func set_state(new_state: int) -> void:
	_state = new_state


static func _ushr(val: int, shift_bits: int) -> int:
	if shift_bits <= 0:
		return val
	if shift_bits >= 64:
		return 0
	var mask: int = (1 << (64 - shift_bits)) - 1
	return (val >> shift_bits) & mask


func next_u63() -> int:
	# SplitMix64 state transition using signed 64-bit wrapping arithmetic.
	_state += -7046029254386353131 # 0x9E3779B97F4A7C15
	var z: int = _state
	z = (z ^ _ushr(z, 30)) * -4658895280553007687 # 0xBF58476D1CE4E5B9
	z = (z ^ _ushr(z, 27)) * -7723592293110705685 # 0x94D049BB133111EB
	z = z ^ _ushr(z, 31)
	return z & 9223372036854775807 # 0x7FFFFFFFFFFFFFFF


func next_float() -> float:
	# 53 bits of mantissa precision in [0.0, 1.0).
	var bits53: int = _ushr(next_u63(), 10)
	return float(bits53) / 9007199254740992.0 # 2^53


func next_float_range(low: float, high: float) -> float:
	if high <= low:
		return low
	return low + next_float() * (high - low)


func next_int_range(low: int, high: int) -> int:
	if high <= low:
		return low
	var span: int = (high - low) + 1
	return low + int(floor(next_float() * float(span)))


func sample_standard_normal() -> float:
	# Deterministic Box-Muller transform.
	var u1: float = maxf(next_float(), 1e-12)
	var u2: float = next_float()
	return sqrt(-2.0 * log(u1)) * cos(TAU * u2)


func sample_clamped_normal(mean_val: float, std_dev: float, min_val: float, has_upper_cap: bool, max_val: float = 1.0) -> float:
	## Normal distribution clamped at min_val on the left, and optionally at max_val on the right.
	var val: float = mean_val if std_dev <= 0.0 else (mean_val + sample_standard_normal() * std_dev)
	val = maxf(min_val, val)
	if has_upper_cap:
		val = minf(max_val, val)
	return val
