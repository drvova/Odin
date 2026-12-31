package main

foreign import lib "lib.c"
foreign lib {
	Point :: struct { x, y: f32 }
	norm :: proc(p: Point) -> f64 ---
}

main :: proc() {
	unsafe { assert(norm(Point{3, 4}) == 25) }
}
