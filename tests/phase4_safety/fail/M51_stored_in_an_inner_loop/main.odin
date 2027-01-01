// expect: E0597 13:41
package main
import "std:fmt"
Row   :: struct { view: []int }
fresh :: proc() -> [dynamic]int { return [dynamic]int{1, 2, 3} }

run :: proc(c: int, inout pw: [dynamic]Row) {
	for inout e in pw {
		d := fresh()
		switch c {
		case 0:
		case 1:
			for i := 0; i < 2; i += 1 { e.view = d[:] }
		}
	}
}

main :: proc() {
	pw := [dynamic]Row{Row{nil}}
	run(1, inout pw)
	fmt.println(pw[0].view[0])
}
