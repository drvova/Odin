package main

import "std:fmt"

Vec :: struct { x, y, z: f64 }
Tag :: enum { Small, Large }

Value :: union {
	u8,
	i64,
	f32,
	string,
	Vec,
	[5]u16,
	Tag,
}

size :: proc(v: Value) -> int {
	switch x in v {
	case u8:     return int(x)
	case i64:    return int(x)
	case f32:    return int(x * 2)
	case string: return len(x)
	case Vec:    return int(x.x + x.y + x.z)
	case [5]u16: return int(x[4])
	case Tag:    return 1000 if x == .Large else 0
	}
	return -1
}

grow :: proc(inout v: Value) {
	#partial switch inout x in v {
	case Vec: x.y *= 10
	case i64: x += 1
	}
}

main :: proc() {
	values := [dynamic]Value{u8(200), i64(-5), f32(1.5), "seven77", Vec{1, 2, 3}, [5]u16{1, 2, 3, 4, 65535}, Tag.Large, nil}
	for inout v in values { grow(inout v) }
	for v in values { fmt.println(v, size(v)) }
	v := values[4]
	v = i64(9) // a smaller payload over a larger one
	n, ok := v.(i64)
	_, bad := v.(Vec)
	fmt.println(n, ok, bad, v == nil, values[7] == nil)
}
