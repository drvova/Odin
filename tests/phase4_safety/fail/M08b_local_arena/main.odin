// expect: E0597
package m08b

Arena :: struct {
	storage: [64]u8,
	used:    int,
}

alloc :: proc(inout arena: Arena, size: int) -> []u8 {
	start := arena.used
	arena.used += size
	return arena.storage[start:arena.used]
}

dangling :: proc() -> []u8 {
	arena: Arena
	block := alloc(inout arena, 16)
	return block
}

main :: proc() {
	view := dangling()
}
