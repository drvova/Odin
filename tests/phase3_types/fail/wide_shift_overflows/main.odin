// expect: E0308
package main

main :: proc() { x := (~170141183460469231731687303715884105727) << 1 }
