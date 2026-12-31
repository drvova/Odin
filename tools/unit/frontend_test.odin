package frontend

import "core:strings"
import "core:testing"

@(private="file")
Expected :: struct { at: string, mode: Mode }

// `at` is the text that must follow the lifted annotation.
// `at` is the text that must follow the lifted annotation.
@(private="file")
expect_modes :: proc(t: ^testing.T, src: string, want: []Expected, loc := #caller_location) {
	lexed := lex(src)
	a, rest := lift_annotations("t.odin", src, lexed.tokens[:])
	testing.expect_value(t, len(rest), len(lexed.tokens)-len(want), loc)
	testing.expect_value(t, len(a.modes), len(want), loc)
	for w in want {
		found := false
		for offset, m in a.modes {
			if m.mode == w.mode && len(src) >= offset+len(w.at) && src[offset:][:len(w.at)] == w.at { found = true }
		}
		testing.expectf(t, found, "no %v annotation before `%s` in `%s`", w.mode, w.at, src, loc = loc)
	}
}

@(test)
lifts_parameter_and_argument_modes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_modes(t, "package p\nf :: proc(in a: T, inout b: T, sink c: T) {}\n", {{"a: T", .In}, {"b: T", .Inout}, {"c: T", .Sink}})
	expect_modes(t, "package p\nf :: proc(a: in T, b: inout [dynamic]int, c: sink T)\n", {{"T", .In}, {"[dynamic]", .Inout}, {"T)", .Sink}})
	expect_modes(t, "package p\ng :: proc() { f(in x, inout y.z, sink w) }\n", {{"x", .In}, {"y.z", .Inout}, {"w)", .Sink}})
	expect_modes(t, "package p\ng :: proc() { y := sink x\nreturn sink y }\n", {{"x", .Sink}, {"y }", .Sink}})
}

@(test)
leaves_ordinary_code_alone :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_modes(t, "package p\ng :: proc() { for x in xs {}\nfor a, b in xs {}\nif x in set {}\nsink := 1\ninout(sink)\nsink = 2 }\n", {})
	expect_modes(t, "package p\n// inout x\ns := \"(inout x)\"\n", {})
}

@(test)
lifts_unsafe_blocks :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	src := "package p\ng :: proc() {\n\tunsafe { x() }\n\tunsafe := T{}\n}\n"
	a, _ := lift_annotations("t.odin", src, lex(src).tokens[:])
	testing.expect_value(t, len(a.unsafe_blocks), 1)
	for offset in a.unsafe_blocks { testing.expect_value(t, src[offset], '{') }
}

@(test)
parses_annotated_source :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sink: Sink
	src := "package p\nconsume :: proc(sink buf: [dynamic]int) {\n\tunsafe { delete(buf) }\n}\nmain :: proc() {\n\tb: [dynamic]int\n\tconsume(sink b)\n}\n"
	f, ok := parse_file(&sink, "t.odin", "t.odin", "t.odin", src)
	testing.expect(t, ok)
	decls := nodes(f, f.syntax.decls)
	testing.expect_value(t, len(decls), 2)
	value := nodes(f, data(f, decls[0]).(Value_Decl).values)[0]
	type := data(f, data(f, value).(Proc_Lit).type).(Proc_Type)
	param := data(f, nodes(f, type.params)[0]).(Field)
	m, found := mode_at(f, nodes(f, param.names)[0])
	testing.expect(t, found && m.mode == .Sink)
	testing.expect_value(t, src[m.span.start:m.span.end], "sink")
}

@(test)
syntax_errors_keep_original_positions :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sink: Sink
	_, ok := parse_file(&sink, "t.odin", "t.odin", "t.odin", "package p\nf :: proc(inout a int) {}\n")
	testing.expect(t, !ok)
	testing.expect(t, error_count(sink) >= 1)
	loc := locate(sink, "t.odin", sink.items[0].labels[0].span.start)
	testing.expect_value(t, loc.line, 2)
	testing.expect_value(t, loc.column, 19)
}

// What comes after a mistake is read again, and the mistake is reported once.
@(test)
goes_on_after_a_syntax_error :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sink: Sink
	src := "package p\nf :: proc() {\n\tif x := {\n\t\ty()\n\t}\n\tz = = 2\n\tw()\n}\n\ng :: proc() { a b }\nh :: struct { x int }\n"
	f, ok := parse_file(&sink, "t.odin", "t.odin", "t.odin", src)
	testing.expect(t, !ok)
	lines: [dynamic]int
	for d in sink.items { append(&lines, locate(sink, "t.odin", d.labels[0].span.start).line) }
	testing.expectf(t, len(lines) == 4 && lines[0] == 3 && lines[1] == 6 && lines[2] == 10 && lines[3] == 11, "%v", lines[:])
	testing.expect(t, f.syntax.decls.count >= 1)
}

@(test)
refuses_deep_nesting :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	deep :: proc(open, middle, close: string, n: int) -> string {
		b := strings.builder_make()
		strings.write_string(&b, "package p\nmain :: proc() {\n")
		for _ in 0..<n { strings.write_string(&b, open) }
		strings.write_string(&b, middle)
		for _ in 0..<n { strings.write_string(&b, close) }
		strings.write_string(&b, "\n}\n")
		return strings.to_string(b)
	}
	for shape in ([][3]string{{"x = ", "1", ""}, {"(", "x", ")"}, {"{", "", "}"}, {"-", "x", ""}, {"x", "", "^"}, {"x: ", "int", ""}, {"f(", "", ")"}, {"if a {} else ", "{}", ""},
		{"", "x", "+1"}, {"", "x", ".y"}, {"[]", "int{}", ""}, {"y := proc() { ", "", "}"}, {"x[", "0", "]"}, {"", "x", " if c else y"}, {"c ? x : ", "x", ""}, {"c ? ", "x", ": y"}, {"x or_else ", "y", ""}, {"x when c else ", "y", ""}, {"if a {", "", "}"}, {"for {", "", "}"}, {"switch { case: ", "", "}"}, {"defer ", "f()", ""}, {"proc(", "", ")"}, {"map[", "int", "]int"}, {"!", "x", ""}, {"struct {a: ", "int", "}"}, {"x[:", "0", "]"}, {"T{", "", "}"}, {"distinct ", "int", ""}, {"^", "int", ""}, {"when a {", "", "}"}, {"do ", "x()", ""}, {"for a in ", "b", ""}, {"unsafe {", "", "}"}}) {
		sink: Sink
		_, ok := parse_file(&sink, "t.odin", "t.odin", "t.odin", deep(shape[0], shape[1], shape[2], 100_000))
		testing.expectf(t, !ok && len(sink.items) >= 1, "%v", shape)
	}
}
