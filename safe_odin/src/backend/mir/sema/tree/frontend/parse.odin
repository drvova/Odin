package frontend

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"
import "syntax"

// Something that parses, but that Safe Odin does not support.
Refusal :: struct { span: Span, what: string }

File :: struct {
	path:        string, // canonical path; the key of the file's diagnostic source
	name:        string, // file name inside its package
	src:         string,
	syntax:      syntax.Tree,
	annotations: Annotations,
	refused:     [dynamic]Refusal,
	for_host:    bool, // its `#+build` tags select it for the machine we are on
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

	f := new(ast.File)
	f.fullpath = path
	f.src = blanked
	before := error_count(sink)
	parsed := parser.parse_file(&p, f) && f.syntax_error_count == 0
	if !parsed && error_count(sink) == before {
		error(sink, "E0001", Span{path, 0, 1}, "file could not be parsed")
	}
	file.for_host = parser.match_build_tags(parser.parse_file_tags(f^), parser.Build_Target{ODIN_OS, ODIN_ARCH, ""})
	if file.for_host { ingest(sink, file, f) }
	return file, parsed && error_count(sink) == before
}

data :: proc(file: ^File, n: Node_Id) -> Data { return file.syntax.nodes[n].data }

nodes :: proc(file: ^File, l: List) -> []Node_Id { return file.syntax.links[l.first:][:l.count] }

node_span :: proc(file: ^File, n: Node_Id) -> Span {
	node := file.syntax.nodes[n]
	return {file.path, node.start, node.end}
}

// The identifier `n`, or "" if it is something else.
name_of :: proc(file: ^File, n: Node_Id) -> string {
	id, _ := data(file, n).(syntax.Ident)
	return id.name
}

mode_at :: proc(file: ^File, n: Node_Id) -> (Annotation, bool) {
	return file.annotations.modes[file.syntax.nodes[n].start]
}
