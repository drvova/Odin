package main

import "std:fmt"
import "vault"

// Everything below is ordinary safe code: the C library, its raw handles and its manual memory
// management end at the border of the package `vault`.
fill :: proc(inout v: vault.Vault, n: int) -> int {
	stored := 0
	for i in 0..<n { if vault.put(inout v, i*i) { stored += 1 } }
	return stored
}

main :: proc() {
	v := vault.make_vault(4)
	fmt.println("stored", fill(inout v, 6), "of 6")
	count, capacity, sum := vault.stats(in v)
	fmt.println("stats", count, capacity, sum)
	for i in 0..=4 {
		if value, ok := vault.get(in v, i); ok { fmt.println(i, value) } else { fmt.println(i, "nothing") }
	}
	fmt.println("drained", vault.drain(sink v))
	fmt.println("open handles", vault.open_handles())
}
