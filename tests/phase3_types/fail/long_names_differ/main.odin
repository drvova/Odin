// expect: E0308 21:10
// The names of both are too long to be shown in full, and say the same but for the last argument.
package main

P  :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }
A1 :: P(int, bool)
A2 :: P(A1, A1)
A3 :: P(A2, A2)
A4 :: P(A3, A3)
A5 :: P(A4, A4)
A6 :: P(A5, A5)
B1 :: P(int, int)
B2 :: P(A1, B1)
B3 :: P(A2, B2)
B4 :: P(A3, B3)
B5 :: P(A4, B4)
B6 :: P(A5, B5)

main :: proc() {
	x: A6
	y: B6 = x
	_ = y
}
