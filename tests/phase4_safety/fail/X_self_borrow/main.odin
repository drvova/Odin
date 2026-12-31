// expect: E0597
package self_borrow

Doc :: struct { text: [dynamic]int, view: []int }

index :: proc(inout d: Doc) { d.view = d.text[:] }

main :: proc() {}
