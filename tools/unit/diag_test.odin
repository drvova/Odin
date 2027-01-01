package diag

import "core:testing"

@(private="file")
SRC :: "package p\n\nmain :: proc() {\n\tbuf := make()\n\tconsume(buf)\n\tx := buf[0]\n}\n"

@(private="file")
span :: proc(needle: string, nth := 0) -> Span {
	n, src := nth, SRC
	for i in 0..=len(SRC)-len(needle) {
		if src[i:][:len(needle)] == needle {
			if n == 0 { return {"p.odin", i, i+len(needle)} }
			n -= 1
		}
	}
	return {}
}

@(test)
renders_primary_and_secondary_spans :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	s: Sink
	add_source(&s, "p.odin", "src/p.odin", SRC)
	d := error(&s, "E0382", span("buf", 2), "use of moved value: `buf`", "value used here after move")
	label(d, &s, span("buf", 1), "value moved here")
	label(d, &s, span("buf", 0), "declared here")
	help(d, &s, "pass `in buf` to lend it instead")
	testing.expect_value(t, render(s, s.items[d-1]),
`error[E0382]: use of moved value: ` + "`buf`" + `
 --> src/p.odin:6:7
  |
4 |     buf := make()
  |     --- declared here
5 |     consume(buf)
  |             --- value moved here
6 |     x := buf[0]
  |          ^^^ value used here after move
  |
  = help: pass ` + "`in buf`" + ` to lend it instead
`)
}

@(test)
elides_distant_lines_and_names_other_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	s: Sink
	add_source(&s, "p.odin", "src/p.odin", SRC)
	add_source(&s, "q.odin", "src/q.odin", "héllo wörld\n")
	d := error(&s, "E0499", span("x"), "m")
	label(d, &s, span("package"), "far")
	label(d, &s, {"q.odin", 7, 13}, "other")
	testing.expect_value(t, render(s, s.items[d-1]),
`error[E0499]: m
 --> src/p.odin:6:2
  |
1 | package p
  | ------- far
...
6 |     x := buf[0]
  |     ^
 ::: src/q.odin:1:7
  |
1 | héllo wörld
  |       ----- other
`)
}

@(test)
identical_errors_are_reported_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	s: Sink
	add_source(&s, "p.odin", "src/p.odin", SRC)
	error(&s, "E0382", span("x"), "m")
	error(&s, "E0382", span("x"), "m")
	error(&s, "E0499", span("x"), "m")
	testing.expect_value(t, len(s.items), 2)
	testing.expect_value(t, error_count(s), 3) // or what has only the second would pass for right
}
