// expect: E0599
package main

Color :: enum { Red }
main :: proc() {
	c := Color.Blue
}
