package vault

import "std:c"

foreign import lib "vault.c"
@(private)
foreign lib {
	Stats :: struct { count, capacity: c.int, sum: i64 }
	vault_put   :: proc(slots: [^]i64, capacity: c.int, count: ^c.int, value: i64) -> bool ---
	vault_stats :: proc(slots: [^]i64, capacity, count: c.int) -> Stats ---
	vault_open  :: proc() -> rawptr ---
	vault_close :: proc(handle: rawptr) ---
	vault_live  :: proc() -> c.int ---
}

// Owns its memory, so forgetting to give it back is impossible.
Vault :: struct { slots: [dynamic]i64, count: i32 }

make_vault :: proc(capacity: int) -> Vault { return Vault{slots = make([dynamic]i64, capacity)} }

put :: proc(inout v: Vault, value: int) -> bool {
	ok: bool
	unsafe { ok = vault_put(raw_data(v.slots), i32(len(v.slots)), &v.count, i64(value)) }
	return ok
}

get :: proc(in v: Vault, index: int) -> (int, bool) {
	if index < 0 || index >= int(v.count) { return 0, false }
	return int(v.slots[index]), true
}

stats :: proc(in v: Vault) -> (count, capacity, sum: int) {
	s: Stats
	unsafe { s = vault_stats(raw_data(v.slots), i32(len(v.slots)), v.count) }
	return int(s.count), int(s.capacity), int(s.sum)
}

// A C handle that lives exactly as long as this call.
drain :: proc(sink v: Vault) -> int {
	total := 0
	unsafe {
		handle := vault_open()
		defer vault_close(handle)
		assert(handle != nil)
	}
	for x in v.slots { total += int(x) }
	return total
}

open_handles :: proc() -> int {
	n: i32
	unsafe { n = vault_live() }
	return int(n)
}
