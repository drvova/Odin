// expect: E0435
package main

f :: proc() -> int { return 1 }

N :: f()
main :: proc() {

}
