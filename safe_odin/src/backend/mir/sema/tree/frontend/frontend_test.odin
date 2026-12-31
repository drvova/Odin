package frontend

import "core:testing"

@(private="file")
Expected :: struct { at: string, mode: Mode }

// `at` is the text that must follow the lifted annotation.
@(private="file")
expect_modes :: proc(t: ^testing.T, src: string, want: []Expected, loc := #caller_location) {
	a, blanked := lift_annotations("t.odin", src)
	testing.expect_value(t, len(blanked), len(src), loc)
	testing.expect_value(t, len(a.modes), len(want), loc)
	for w in want {
		found := false
		for offset, m in a.modes {
			if m.mode == w.mode && len(src) >= offset+len(w.at) && src[offset:][:len(w.at)] == w.at { found = true }
		}
		testing.expectf(t, found, "no %v annotation before `%s` in `%s`", w.mode, w.at, src, loc = loc)
	}
	delete(a.modes)
	delete(a.unsafe_blocks)
	delete(blanked)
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
	a, _ := lift_annotations("t.odin", src)
	testing.expect_value(t, len(a.unsafe_blocks), 1)
	for offset in a.unsafe_blocks { testing.expect_value(t, src[offset], '{') }
}

@(test)
parses_annotated_source_with_the_stock_parser :: proc(t: ^testing.T) {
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
	testing.expect(t, error_count(&sink) >= 1)
	loc := locate(&sink, "t.odin", sink.items[0].labels[0].span.start)
	testing.expect_value(t, loc.line, 2)
	testing.expect_value(t, loc.column, 19)
}
