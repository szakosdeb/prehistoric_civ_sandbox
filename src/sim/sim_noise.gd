class_name SimNoise
extends RefCounted

## Pure-GDScript deterministic 2D fractal value noise for reproducible map generation.

var _seed: int = 0


func _init(noise_seed: int = 0) -> void:
	_seed = noise_seed


static func _hash2d(ix: int, iy: int, seed_val: int) -> float:
	var h: int = ix * 374761393 + iy * 668265263 + seed_val * 1442695041
	h = (h ^ SimRng._ushr(h, 13)) * 1274126177
	h = h ^ SimRng._ushr(h, 16)
	var pos_bits: int = h & 1073741823 # 2^30 - 1
	return float(pos_bits) / 1073741823.0


static func _smooth(t: float) -> float:
	# Quintic smoothstep: 6t^5 - 15t^4 + 10t^3
	return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


func sample_single(x: float, y: float, octave_seed: int) -> float:
	var ix: int = int(floor(x))
	var iy: int = int(floor(y))
	var fx: float = _smooth(x - float(ix))
	var fy: float = _smooth(y - float(iy))

	var v00: float = _hash2d(ix, iy, octave_seed)
	var v10: float = _hash2d(ix + 1, iy, octave_seed)
	var v01: float = _hash2d(ix, iy + 1, octave_seed)
	var v11: float = _hash2d(ix + 1, iy + 1, octave_seed)

	var nx0: float = lerpf(v00, v10, fx)
	var nx1: float = lerpf(v01, v11, fx)
	return lerpf(nx0, nx1, fy)


func fbm(x: float, y: float, octaves: int = 4, lacunarity: float = 2.0, gain: float = 0.5) -> float:
	var sum_val: float = 0.0
	var amp: float = 1.0
	var freq: float = 1.0
	var amp_sum: float = 0.0
	for i in range(octaves):
		sum_val += amp * sample_single(x * freq, y * freq, _seed + i * 7919)
		amp_sum += amp
		amp *= gain
		freq *= lacunarity
	if amp_sum <= 0.0:
		return 0.5
	return clampf(sum_val / amp_sum, 0.0, 1.0)


func ridged(x: float, y: float, octaves: int = 3) -> float:
	# Ridged multifractal for cohesive mountain chains and passes.
	var sum_val: float = 0.0
	var amp: float = 1.0
	var freq: float = 1.0
	var amp_sum: float = 0.0
	for i in range(octaves):
		var n: float = sample_single(x * freq, y * freq, _seed + 104729 + i * 6151)
		var ridge: float = 1.0 - absf(n * 2.0 - 1.0)
		sum_val += amp * (ridge * ridge)
		amp_sum += amp
		amp *= 0.5
		freq *= 2.1
	if amp_sum <= 0.0:
		return 0.0
	return clampf(sum_val / amp_sum, 0.0, 1.0)
