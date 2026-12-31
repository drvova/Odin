// expect: E0505
package move_self_borrow

Doc :: struct { text: [dynamic]int, view: []int }

consume :: proc(sink d: Doc) {}

main :: proc() {
	d := Doc{text = make([dynamic]int, 3)}
	d.view = d.text[:]
	consume(sink d)
}
