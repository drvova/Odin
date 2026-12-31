package frontend

import "std:fmt"
import "std:strings"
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

// The strings have to outlive the file.
parse_file :: proc(inout sink: Sink, path, name, display, src: string) -> (file: File, ok: bool) {
	add_source(inout sink, path, display, src)
	before := error_count(sink)
	lexed := lex(src)
	f := File{path = path, name = name, src = src, for_host = is_for_host(lexed.tags[:])}
	report(inout sink, path, f.for_host, sink lexed.problems)
	if error_count(sink) > before { return f, false }

	annotations, tokens := lift_annotations(path, src, lexed.tokens[:])
	parsed := parse_tokens(sink tokens, src)
	f.annotations = annotations
	if f.for_host {
		for x in parsed.problems { if x.kind == .Unsupported { append(inout f.refused, Refusal{Span{path, x.start, x.end}, strings.leak(clone(x.text))}) } }
		f.syntax = parsed.tree
	}
	report(inout sink, path, f.for_host, sink parsed.problems)
	return f, error_count(sink) == before
}

@(private="file")
report :: proc(inout sink: Sink, path: string, for_host: bool, sink problems: [dynamic]Problem) {
	for x in problems {
		span := Span{path, x.start, x.end}
		switch x.kind {
		case .Unsupported:
		case .Syntax: error(inout sink, "E0001", span, clone(x.text), "syntax error")
		case .Unreadable:
			if for_host { error(inout sink, "E0658", span, fmt.aprintf("%s: not supported by Safe Odin yet", x.text), "unsupported") }
		}
	}
}

// A name in a `#+build` line: whether it is known, and whether it is the machine we are on.
@(private="file")
Target :: struct { is_os, is_arch, is_host: bool }

@(private="file")
target :: proc(name: string) -> Target {
	os, arch := "", ""
	when ODIN_OS == .Windows { os = "windows" } else when ODIN_OS == .Darwin { os = "darwin" } else when ODIN_OS == .Linux { os = "linux" }
	when ODIN_ARCH == .amd64 { arch = "amd64" } else when ODIN_ARCH == .arm64 { arch = "arm64" }
	for x in ([]string{"windows", "darwin", "linux", "freebsd", "openbsd", "netbsd", "wasi", "js", "orca", "uefi", "freestanding"}) {
		if strings.equal_fold(name, x) { return Target{is_os = true, is_host = x == os} }
	}
	for x in ([]string{"amd64", "i386", "arm32", "arm64", "wasm32", "wasm64p32", "riscv64"}) {
		if strings.equal_fold(name, x) { return Target{is_arch = true, is_host = x == arch} }
	}
	return Target{}
}

// Every `#+build` line has to hold, and one of its alternatives is enough: `#+build linux amd64, !windows`.
@(private="file")
is_for_host :: proc(tags: []string) -> bool {
	for tag in tags {
		spaced, _ := strings.replace_all(tag, "\t", " ")
		line := strings.trim_space(spaced)
		if line == "ignore" { return false }
		if !strings.has_prefix(line, "build ") { continue }
		some := false
		for alternative in strings.split(line[len("build "):], ",") { if alternative_holds(alternative) { some = true } }
		if !some { return false }
	}
	return true
}

@(private="file")
alternative_holds :: proc(text: string) -> bool {
	names_os, names_arch, os, arch := false, false, false, false
	for word in strings.split(text, " ") {
		name := strings.trim_prefix(strings.trim_space(word), "!")
		if name == "ignore" { return false }
		t := target(name)
		if strings.trim_space(word) != name {
			if t.is_host { return false }
			continue
		}
		if t.is_os {
			names_os = true
			os ||= t.is_host
		}
		if t.is_arch {
			names_arch = true
			arch ||= t.is_host
		}
	}
	return (os || !names_os) && (arch || !names_arch)
}

data :: proc(file: File, n: Node_Id) -> Data { return file.syntax.nodes[n].data }

nodes :: proc(file: File, l: List) -> []Node_Id { return file.syntax.links[l.first:][:l.count] }

node_span :: proc(file: File, n: Node_Id) -> Span {
	node := file.syntax.nodes[n]
	return Span{file.path, node.start, node.end}
}

// The identifier `n`, or "" if it is something else.
name_of :: proc(file: File, n: Node_Id) -> string {
	id, _ := data(file, n).(syntax.Ident)
	return id.name
}

mode_at :: proc(file: File, n: Node_Id) -> (Annotation, bool) {
	a, ok := file.annotations.modes[file.syntax.nodes[n].start]
	return a, ok
}
