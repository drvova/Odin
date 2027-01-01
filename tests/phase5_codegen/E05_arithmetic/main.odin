package main

import "std:fmt"

Celsius :: struct { bits: u32 }

add :: proc(a, b: i64) -> i64 { return a + b }
mul :: proc(a, b: i64) -> i64 { return a * b }
shl :: proc(x: int, n: uint) -> int { return x << n }
shr :: proc(x: int, n: uint) -> int { return x >> n }

main :: proc() {
	big := max(i64)
	fmt.println(add(big, 1), add(min(i64), -1), mul(big, big), -min(i64))
	fmt.println(shl(1, 64), shl(1, 63), shl(-1, 4), shr(-8, 1), shr(-8, 64), shr(8, 64))
	small: i8 = 127
	small += 1
	tiny: i8 = -128
	tiny = tiny * tiny - 1
	word: u16 = 65535
	word *= word
	fmt.println(small, tiny, word, u8(300 - int(small)), i32(big))
	fmt.println(-7 / 2, big / -7, -7 % 3, -7 %% 3, 7 %% -3)
	huge := 1.0e300
	zero := 0.0
	fmt.println(int(huge), i8(-huge), u8(-1.5), int(zero / zero), f32(0.1), 1.0 / 3.0, u64(1.8e19))
	bits: u64
	unsafe { bits = transmute(u64)f64(1.5) }
	fmt.println(bits, abs(min(i64)), min(3, 4), max(2.5, 1.5))
}
