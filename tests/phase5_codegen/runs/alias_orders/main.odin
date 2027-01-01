package main

import "core:fmt"

// An alias of an alias, before the type that leads back to it.
List  :: Items
Items :: [dynamic]Value
Value :: struct { kids: List, n: int }

// A procedure type that mentions two types, each of which mentions it.
F :: proc(x: X, y: Y) -> int
X :: struct { f: F, n: int }
Y :: struct { f: F, n: int }

Two  :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }
Both :: Two(P, Q)
P    :: struct { t: Both }
Q    :: struct { t: Both, k: int }

add :: proc(x: X, y: Y) -> int { return x.n + y.n }

main :: proc() {
	root := Value{n = 1}
	append(inout root.kids, Value{n = 2})
	items: Items
	append(inout items, Value{n = 3})
	append(inout items, Value{n = 4})
	root.kids[0].kids = items
	fmt.println(root.kids[0].n, len(root.kids[0].kids), root.kids[0].kids[1].n)
	fmt.println(add(X{add, 3}, Y{add, 4}))
	both: Both
	append(inout both.b, Q{k = 3})
	fmt.println(both.b[0].k, len(both.b[0].t.a))
}
