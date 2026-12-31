// expect: E0382 8:9
package main

main :: proc() {
	m: map[String]int
	k := clone("key")
	m[k] = 1
	assert(len(k) == 3)
}
