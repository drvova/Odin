// expect: E0507
package main
g    :: proc(m: map[int]String) -> bool { s := m[1] or_return; return s == "" }
main :: proc() { m: map[int]String; _ = g(m) }
