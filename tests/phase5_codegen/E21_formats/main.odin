package main

import "std:fmt"

Point :: struct { x, y: int }
Color :: enum { Red, Green }

main :: proc() {
	fmt.printfln("[%5d] [%-5d] [%05d] [%05d] [%2d]", 42, 42, 42, -42, 12345)
	fmt.printfln("[%x] [%X] [%o] [%08x] [%x] [%x]", 255, 255, 8, u32(0xbeef), -255, min(int))
	fmt.printfln("[%x] [%x] [%4x] [%-4x]", max(u64), i8(-128), 'A', u8(7))
	fmt.printfln("[%f] [%.0f] [%.1f] [%8.2f] [%-8.2f] [%08.2f]", 1.0, 2.5, 2.25, 3.14159, 3.14159, -3.14159)
	fmt.printfln("[%6s] [%-6s] [%6s] [%2s] [%3c] [%6t] [%6v]", "ab", "ab", "é€", "long", 'x', true, 1.5)
	fmt.printfln("[%12v] [%-8v] [%8v]", Point{1, 2}, Color.Green, Color.Red)
	fmt.printfln("%.100f|%.3f", 0.1, 1e300 == 1e300 ? 1.0e15 : 0)
	fmt.println(len(fmt.aprintf("%.100f", max_float())), len(fmt.aprintf("%1024d", 1)))

	text := fmt.aprintf("%d-%s", 7, "x")
	lines := fmt.aprintln("a", 1, true)
	fmt.print(text, fmt.aprint("a", 1, "b"), lines)
	fmt.println(fmt.aprint() == "", fmt.tprintf("%v", Point{3, 4}), fmt.aprintfln("%%"))

	out: [dynamic]u8
	for i in 0..<3 { fmt.sbprintf(inout out, "%d,", i) }
	fmt.sbprintln(inout out, "end", in text)
	fmt.sbprintfln(inout out, "%s", text)
	fmt.print(string(out[:]))

	fmt.append_uint(inout out, max(u64), 36)
	fmt.append_uint(inout out, 5, 2, 8)
	fmt.append_int(inout out, min(int), 16)
	fmt.append_int(inout out, 0)
	fmt.println(string(out[len(out)-39:]))
	fmt.println(fmt.hex([]u8{0, 15, 255}), fmt.hex(nil) == "")
	for s in ([]string{"1.5", "-2e3", ".5", "", "e", "1.5x", "inf", "0x10", "1e", " 1"}) {
		v, ok := fmt.parse_float(s)
		if ok { fmt.println(s, v) } else { fmt.println(s, "is not a number") }
	}
}

max_float :: proc() -> f64 { return 1.7976931348623157e308 }
