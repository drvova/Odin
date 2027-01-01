package lib

P  :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }
T  :: struct { v: int }
A1 :: P(T, string)
A2 :: P(A1, A1)
A3 :: P(A2, A2)
A4 :: P(A3, A3)
A5 :: P(A4, A4)
F1 :: proc(a: T, b: T) -> T
F2 :: proc(a: F1, b: F1) -> F1
F3 :: proc(a: F2, b: F2) -> F2
F4 :: proc(a: F3, b: F3) -> F3

count   :: proc(x: $T) -> int { return len(x.a) + 10*len(x.b) }
f1      :: proc(a: T, b: T) -> T { return T{a.v + b.v} }
f2      :: proc(a: F1, b: F1) -> F1 { return b }
f3      :: proc(a: F2, b: F2) -> F2 { return b }
f4      :: proc(a: F3, b: F3) -> F3 { return b }
make_it :: proc(n: int) -> A5 { x: A5; for _ in 0..<n { append(inout x.a, A4{}) }; assert(count(x) == n); return x }
get     :: proc() -> F4 { return f4 }
