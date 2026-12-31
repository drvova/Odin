package main

import "std:fmt"
import "core:thread"

Item  :: struct { name: String, tags: [dynamic]String }
Node  :: struct { value: int, children: map[string]Node }
Shape :: union { int, [dynamic]int, map[int]String }

item :: proc(name: string, tags: []string) -> Item {
	it := Item{name = clone(name)}
	for t in tags { append(inout it.tags, clone(t)) }
	return it
}

insert :: proc(inout n: Node, path: []string, value: int) {
	if len(path) == 0 { n.value = value; return }
	if path[0] not_in n.children { n.children[path[0]] = Node{} }
	insert(inout n.children[path[0]], path[1:], value)
}

sum :: proc(n: Node) -> int {
	total := n.value
	for _, child in n.children { total += sum(child) }
	return total
}

group :: proc(words: []string) -> map[int][dynamic]string {
	out: map[int][dynamic]string
	for w in words {
		if len(w) not_in out { out[len(w)] = nil }
		append(inout out[len(w)], w)
	}
	return out
}

consume :: proc(sink m: map[String][dynamic]int) -> int { return len(m) }

work :: proc(sink jobs: map[String]int) {
	total := 0
	for name, n in jobs { total += n * len(name) }
	assert(total == 7)
}

main :: proc() {
	// Values and keys that own memory: replaced, removed, cleared and dropped exactly once.
	m: map[String][dynamic]int
	m[clone("a")] = [dynamic]int{1, 2}
	m[clone("b")] = [dynamic]int{3}
	m[clone("a")] = [dynamic]int{4, 5, 6}
	append(inout m["b"], 7, 8)
	m["b"][0] = 30
	fmt.println(m, len(m["a"]), len(m["nothing"]), "a" in m)
	key, value := delete_key(inout m, "a")
	fmt.println(key, value, m)
	delete_key(inout m, "b")
	delete_key(inout m, "b")
	fmt.println(m)
	m[key] = value
	fmt.println(m)
	fmt.println(consume(sink m))

	// Structs with fields that own memory.
	items: map[int]Item
	for i in 0..<20 { items[i%5] = item(fmt.aprint("item", i), {"x", "y"}) }
	append(inout items[3].tags, fmt.aprint("z"))
	items[4].name = clone("four")
	fmt.println(items[3], items[4], len(items))
	copy := clone(items)
	clear(inout items)
	fmt.println(len(items), len(copy), copy[0])
	for _, inout it in copy { clear(inout it.tags); it.name = clone("same") }
	fmt.println(copy[2])

	// A type that contains itself through a map.
	root: Node
	insert(inout root, {"usr", "bin", "odin"}, 5)
	insert(inout root, {"usr", "lib"}, 6)
	insert(inout root, {"etc"}, 7)
	insert(inout root, {"usr", "bin", "odin"}, 8)
	fmt.println(sum(root), root)
	other := clone(root.children["usr"])
	root = Node{value = 1}
	fmt.println(sum(root), sum(other))

	// Maps of maps, and in unions.
	table: map[string]map[string]int
	table["x"] = map[string]int{"a" = 1}
	table["x"]["b"] = 2
	table["y"] = nil
	table["y"]["c"] += 3
	fmt.println(table, table["x"]["b"], table["z"]["b"])
	_, inner := delete_key(inout table, "x")
	fmt.println(inner)
	shapes: [dynamic]Shape
	append(inout shapes, 1, [dynamic]int{2}, map[int]String{3 = clone("three")})
	fmt.println(shapes)
	shapes[2] = nil
	words := group({"a", "bc", "d", "ef", "ghi"})
	fmt.println(words)

	// Handed to another thread.
	jobs: map[String]int
	jobs[clone("ab")] = 2
	jobs[clone("xyz")] = 1
	t := thread.spawn(work, sink jobs)
	thread.join(sink t)

	// Left early, on every path.
	for i in 0..<4 {
		local := map[int]String{i = fmt.aprint(i)}
		if i == 1 { continue }
		if i == 3 { break }
		if i == 2 { moved := local; assert(len(moved) == 1) }
	}
}
