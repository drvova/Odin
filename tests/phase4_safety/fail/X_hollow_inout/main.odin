// expect: E0381
package hollow_inout

consume :: proc(sink buf: [dynamic]int) {}
steal :: proc(inout buf: [dynamic]int) { consume(sink buf) }

main :: proc() {}
