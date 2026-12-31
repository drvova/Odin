// What arithmetic on floating-point numbers needs from the machine. `math` in the strict sense can be written on top of it.
package math

foreign import libm "system:m"
@(private)
foreign libm {
	sqrt  :: proc(x: f64) -> f64 ---
	sqrtf :: proc(x: f32) -> f32 ---
	fma   :: proc(a, b, c: f64) -> f64 ---
	fmaf  :: proc(a, b, c: f32) -> f32 ---
}

// The IEEE 754 encoding of a number, and the number that an encoding stands for. Every pattern of bits is a number or a NaN.
f64_bits :: proc(x: f64) -> u64 { unsafe { return transmute(u64)x } }
f32_bits :: proc(x: f32) -> u32 { unsafe { return transmute(u32)x } }

f64_from_bits :: proc(bits: u64) -> f64 { unsafe { return transmute(f64)bits } }
f32_from_bits :: proc(bits: u32) -> f32 { unsafe { return transmute(f32)bits } }

// Rounded correctly, so the same on every machine.
sqrt_f64 :: proc(x: f64) -> f64 { unsafe { return sqrt(x) } }
sqrt_f32 :: proc(x: f32) -> f32 { unsafe { return sqrtf(x) } }

// `a*b + c`, rounded once.
fused_mul_add_f64 :: proc(a, b, c: f64) -> f64 { unsafe { return fma(a, b, c) } }
fused_mul_add_f32 :: proc(a, b, c: f32) -> f32 { unsafe { return fmaf(a, b, c) } }
