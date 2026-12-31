// expect: E0275
package main

f0 :: proc() -> int { return 1 }
f1 :: proc(a: int = f0(), b: int = f0()) -> int { return a+b }
f2 :: proc(a: int = f1(), b: int = f1()) -> int { return a+b }
f3 :: proc(a: int = f2(), b: int = f2()) -> int { return a+b }
f4 :: proc(a: int = f3(), b: int = f3()) -> int { return a+b }
f5 :: proc(a: int = f4(), b: int = f4()) -> int { return a+b }
f6 :: proc(a: int = f5(), b: int = f5()) -> int { return a+b }
f7 :: proc(a: int = f6(), b: int = f6()) -> int { return a+b }
f8 :: proc(a: int = f7(), b: int = f7()) -> int { return a+b }
f9 :: proc(a: int = f8(), b: int = f8()) -> int { return a+b }
f10 :: proc(a: int = f9(), b: int = f9()) -> int { return a+b }
f11 :: proc(a: int = f10(), b: int = f10()) -> int { return a+b }
f12 :: proc(a: int = f11(), b: int = f11()) -> int { return a+b }
f13 :: proc(a: int = f12(), b: int = f12()) -> int { return a+b }
f14 :: proc(a: int = f13(), b: int = f13()) -> int { return a+b }

main :: proc() { x := f14() }
