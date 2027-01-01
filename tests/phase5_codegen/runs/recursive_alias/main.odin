package main

import "core:fmt"

// Each alias comes before the type it leads back to.
Array  :: [dynamic]Value
Object :: map[string]Value

Value :: union { int, Array, Object }

Visit    :: proc(n: Node) -> int
Node     :: struct { value: int, next: Children, visit: Visit }
Children :: [dynamic]Node

sum :: proc(v: Value) -> int {
	#partial switch x in v {
	case int: return x
	case Array:
		total := 0
		for e in x { total += sum(e) }
		return total
	case Object:
		total := 0
		for _, e in x { total += sum(e) }
		return total
	}
	return 0
}

value_of :: proc(n: Node) -> int { return n.value }

main :: proc() {
	inner: Array
	append(inout inner, Value(2))
	append(inout inner, Value(3))
	object: Object
	object["a"] = Value(sink inner)
	object["b"] = Value(4)
	outer: Array
	append(inout outer, Value(sink object))
	append(inout outer, Value(1))
	fmt.println(sum(Value(sink outer)))
	root := Node{value = 1, visit = value_of}
	append(inout root.next, Node{value = 7, visit = value_of})
	fmt.println(root.visit(root), root.next[0].visit(root.next[0]))
}
