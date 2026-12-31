// expect: E0506 9:2
package main

main :: proc() {
	names: [dynamic]String
	append(inout names, "a")
	index: map[string]int
	for n, i in names { index[n] += i }
	names[0] = "b"
	assert("a" in index)
}
