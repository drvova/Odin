package frontend

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"

File :: struct {
	path:        string, // canonical path; the key of the file's diagnostic source
	name:        string, // file name inside its package
	src:         string,
	ast:         ^ast.File,
	annotations: Annotations,
}

@(private)
Parse_State :: struct {
	sink: ^Sink,
	path: string,
}

parse_file :: proc(sink: ^Sink, path, name, display, src: string) -> (file: ^File, ok: bool) {
	add_source(sink, path, display, src)
	file = new(File)
	file.path = path
	file.name = name
	file.src  = src

	blanked: string
	file.annotations, blanked = lift_annotations(path, src)

	on_error :: proc(pos: tokenizer.Pos, msg: string, args: ..any) {
		st := (^Parse_State)(context.user_ptr)
		error(st.sink, "E0001", Span{st.path, pos.offset, pos.offset+1}, fmt.aprintf(msg, ..args), "syntax error")
	}
	state := Parse_State{sink, path}
	context.user_ptr = &state

	p := parser.default_parser()
	p.err  = on_error
	p.warn = nil

	file.ast = new(ast.File)
	file.ast.fullpath = path
	file.ast.src = blanked
	before := error_count(sink)
	parsed := parser.parse_file(&p, file.ast)
	if !parsed && error_count(sink) == before {
		error(sink, "E0001", Span{path, 0, 1}, "file could not be parsed")
	}
	return file, parsed && file.ast.syntax_error_count == 0 && error_count(sink) == before
}

// Whether the file's `#+build` tags select it for the host target.
matches_host :: proc(file: ^File) -> bool {
	tags := parser.parse_file_tags(file.ast^)
	return parser.match_build_tags(tags, parser.Build_Target{ODIN_OS, ODIN_ARCH, ""})
}

node_span :: proc(file: ^File, n: ^ast.Node) -> Span {
	start := clamp(n.pos.offset, 0, len(file.src))
	end := clamp(n.end.offset, start, len(file.src))
	if end == start { end = min(start+1, len(file.src)) }
	return {file.path, start, end}
}

token_span :: proc(file: ^File, t: tokenizer.Token) -> Span {
	return {file.path, t.pos.offset, t.pos.offset+max(1, len(t.text))}
}

mode_at :: proc(file: ^File, n: ^ast.Node) -> (Annotation, bool) {
	return file.annotations.modes[n.pos.offset]
}
