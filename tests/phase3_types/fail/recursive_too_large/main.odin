// expect: E0308 3:27
package main
T :: struct { m: [dynamic][1<<30]T, x: [10]int }
main :: proc() { t: T; assert(len(t.m) == 0) }
