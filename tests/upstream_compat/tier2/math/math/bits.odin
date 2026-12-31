package math

import "std:math"

// `transmute` for the callers of this package, which upstream leaves to them.
f64_bits :: proc(x: f64) -> u64 { return math.f64_bits(x) }
f32_bits :: proc(x: f32) -> u32 { return math.f32_bits(x) }

f64_from_bits :: proc(bits: u64) -> f64 { return math.f64_from_bits(bits) }
f32_from_bits :: proc(bits: u32) -> f32 { return math.f32_from_bits(bits) }
