// expect: E0507
package move_out_of_in

consume :: proc(sink buf: [dynamic]int) {}
steal :: proc(in buf: [dynamic]int) { consume(sink buf) }

main :: proc() {}
