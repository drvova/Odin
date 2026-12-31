package main

import "std:c"
import "std:fmt"

foreign import geometry "geometry.c"
foreign geometry {
	Point :: struct { x, y: f64 }
	Pixel :: struct { r, g, b: u8, visible: bool, depth: i16 }
	Shape :: struct { // larger than any register pair, with padding, an array and a nested struct
		tag:     u8,
		origin:  Point,
		samples: [3]i32,
		pixel:   Pixel,
		label:   cstring,
		next:    ^Point,
	}
	translate  :: proc(p: Point, dx: f64, dy: f64) -> Point ---
	invert     :: proc(p: Pixel) -> Pixel ---
	grow       :: proc(s: Shape, by: i32) -> Shape ---
	shape_size :: proc() -> c.size_t ---
	count_if   :: proc(p: [^]Point, n: c.int, test: proc(p: rawptr) -> bool) -> c.int ---
	moved      :: proc(p: ^Point) -> ^Point ---

	@(link_name="struct divided")
	Division :: struct { quot, rem: c.int }
	divide   :: proc(a, b: c.int) -> Division ---
}

main :: proc() {
	before := Point{1.5, -2}
	after: Point
	unsafe { after = translate(before, 10, 20) }
	fmt.println(before, after)

	pixel: Pixel
	unsafe { pixel = invert(Pixel{r = 1, g = 2, b = 3, visible = false, depth = -300}) }
	fmt.println(pixel)

	anchor := Point{7, 8}
	unsafe {
		s := grow(Shape{tag = 9, origin = after, samples = {1, 2, 3}, pixel = pixel, label = "shape", next = &anchor}, 100)
		fmt.println(s.tag, s.origin, s.samples, s.pixel, s.label, s.next^)
		assert(shape_size() == 64)
		points := [3]Point{{1, 0}, {-1, 0}, {5, 5}}
		fmt.println(count_if(([^]Point)(&points[0]), 3, proc(p: rawptr) -> bool {
			positive: bool
			unsafe { positive = (^Point)(p).x > 0 }
			return positive
		}))
		p := moved(&anchor)
		p.x += 1
	}
	fmt.println(anchor)

	d: Division
	unsafe { d = divide(-17, 5) }
	fmt.println(d.quot, d.rem)
}
