// expect: E0004
package main

Color :: enum { Red, Green }
main :: proc() {
	c := Color.Red
	switch c {
	case .Red:
	}
}
