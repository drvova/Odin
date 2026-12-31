// expect: E0308 7:4
package main

main :: proc() {
	m: map[String]int
	key: string = "a"
	m[key] = 1
}
