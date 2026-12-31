// rustc-style multi-span diagnostics. Bottom of the compiler's package tree: it knows nothing
// about Odin syntax, only about byte ranges in named sources.
package diag

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"

// A half-open byte range `[start, end)` inside the source registered under `file`.
Span :: struct {
	file:  string,
	start: int,
	end:   int,
}

Label :: struct {
	span:    Span,
	text:    string,
	primary: bool,
}

Diagnostic :: struct {
	code:    string,
	message: string,
	labels:  [dynamic]Label,
	notes:   [dynamic]string,
	helps:   [dynamic]string,
}

Source :: struct {
	display: string, // path shown to the user
	text:    string,
	lines:   []int,  // byte offset of the start of every line
}

Sink :: struct {
	sources: map[string]Source,
	items:   [dynamic]^Diagnostic,
	seen:    map[string]bool,
	color:   bool,
}

add_source :: proc(s: ^Sink, path, display, text: string) {
	lines: [dynamic]int
	append(&lines, 0)
	for i in 0..<len(text) {
		if text[i] == '\n' {
			append(&lines, i+1)
		}
	}
	s.sources[path] = Source{display, text, lines[:]}
}

// Reports an error; the returned diagnostic can be extended with `label`, `note` and `help`.
// An error identical to an earlier one (same code, place and message, as happens when a generic
// body is checked once per instance) is returned but not recorded twice.
error :: proc(s: ^Sink, code: string, span: Span, message: string, label_text := "") -> ^Diagnostic {
	d := new(Diagnostic)
	d.code = code
	d.message = message
	append(&d.labels, Label{span, label_text, true})
	key := fmt.aprintf("%s|%s|%d|%s", code, span.file, span.start, message)
	if key not_in s.seen {
		s.seen[key] = true
		append(&s.items, d)
	}
	return d
}

label :: proc(d: ^Diagnostic, span: Span, text: string) -> ^Diagnostic {
	if span.file != "" {
		append(&d.labels, Label{span, text, false})
	}
	return d
}

help :: proc(d: ^Diagnostic, text: string) -> ^Diagnostic {
	append(&d.helps, text)
	return d
}

note :: proc(d: ^Diagnostic, text: string) -> ^Diagnostic {
	append(&d.notes, text)
	return d
}

error_count :: proc(s: ^Sink) -> int {
	return len(s.items)
}

Location :: struct {
	line:   int, // 1-based
	column: int, // 1-based, in runes
}

locate :: proc(s: ^Sink, file: string, offset: int) -> Location {
	src, ok := s.sources[file]
	if !ok {
		return {1, 1}
	}
	line := line_of(src, offset)
	start := src.lines[line]
	end := clamp(offset, start, len(src.text))
	return {line+1, utf8.rune_count_in_string(src.text[start:end])+1}
}

display_path :: proc(s: ^Sink, file: string) -> string {
	if src, ok := s.sources[file]; ok {
		return src.display
	}
	return file
}

@(private)
line_of :: proc(src: Source, offset: int) -> int {
	lo, hi := 0, len(src.lines)
	for lo+1 < hi {
		mid := (lo+hi)/2
		if src.lines[mid] <= offset {
			lo = mid
		} else {
			hi = mid
		}
	}
	return lo
}

@(private)
line_text :: proc(src: Source, line: int) -> string {
	start := src.lines[line]
	end := src.lines[line+1]-1 if line+1 < len(src.lines) else len(src.text)
	return strings.trim_right(src.text[start:max(start, end)], "\r")
}

@(private)
TAB :: 4

@(private)
visual_width :: proc(s: string) -> (w: int) {
	for r in s {
		w += TAB if r == '\t' else 1
	}
	return
}

@(private)
Style :: enum { Error, Bold, Blue, Reset }

@(private)
paint :: proc(b: ^strings.Builder, color: bool, style: Style) {
	if !color {
		return
	}
	switch style {
	case .Error: strings.write_string(b, "\x1b[1;31m")
	case .Bold:  strings.write_string(b, "\x1b[1m")
	case .Blue:  strings.write_string(b, "\x1b[1;34m")
	case .Reset: strings.write_string(b, "\x1b[0m")
	}
}

@(private)
Placed :: struct {
	using label: Label,
	line:  int,
	order: int,
}

render :: proc(s: ^Sink, d: ^Diagnostic) -> string {
	b := strings.builder_make()
	paint(&b, s.color, .Error)
	fmt.sbprintf(&b, "error[%s]", d.code)
	paint(&b, s.color, .Reset)
	paint(&b, s.color, .Bold)
	fmt.sbprintf(&b, ": %s\n", d.message)
	paint(&b, s.color, .Reset)

	max_line := 1
	files: [dynamic]string
	for l in d.labels {
		if src, ok := s.sources[l.span.file]; ok {
			max_line = max(max_line, line_of(src, l.span.start)+1)
		}
		found := false
		for f in files {
			if f == l.span.file { found = true }
		}
		if !found {
			append(&files, l.span.file)
		}
	}
	gutter := len(fmt.tprint(max_line))

	bar :: proc(b: ^strings.Builder, s: ^Sink, gutter: int, mark: string) {
		for _ in 0..=gutter { strings.write_byte(b, ' ') }
		paint(b, s.color, .Blue)
		strings.write_string(b, mark)
		paint(b, s.color, .Reset)
	}

	for file, file_index in files {
		src, known := s.sources[file]
		placed: [dynamic]Placed
		anchor := -1
		for l, i in d.labels {
			if l.span.file == file {
				append(&placed, Placed{l, line_of(src, l.span.start) if known else 0, i})
				if anchor < 0 { anchor = l.span.start }
			}
		}
		loc := locate(s, file, anchor)
		for _ in 0..<gutter { strings.write_byte(&b, ' ') }
		paint(&b, s.color, .Blue)
		strings.write_string(&b, "--> " if file_index == 0 else "::: ")
		paint(&b, s.color, .Reset)
		if !known {
			fmt.sbprintf(&b, "%s\n", file)
			continue
		}
		fmt.sbprintf(&b, "%s:%d:%d\n", src.display, loc.line, loc.column)
		bar(&b, s, gutter, "|\n")

		// Insertion sort by line, then column: label lists are tiny.
		for i in 1..<len(placed) {
			for j := i; j > 0 && placed[j].span.start < placed[j-1].span.start; j -= 1 {
				placed[j], placed[j-1] = placed[j-1], placed[j]
			}
		}

		prev := -1
		for p, i in placed {
			if p.line != prev {
				if prev >= 0 && p.line > prev+1 {
					strings.write_string(&b, "...\n")
				}
				num := fmt.tprint(p.line+1)
				paint(&b, s.color, .Blue)
				for _ in 0..<gutter-len(num) { strings.write_byte(&b, ' ') }
				fmt.sbprintf(&b, "%s | ", num)
				paint(&b, s.color, .Reset)
				for r in line_text(src, p.line) {
					if r == '\t' {
						for _ in 0..<TAB { strings.write_byte(&b, ' ') }
					} else {
						strings.write_rune(&b, r)
					}
				}
				strings.write_byte(&b, '\n')
				prev = p.line
			}
			text := line_text(src, p.line)
			base := src.lines[p.line]
			from := clamp(p.span.start-base, 0, len(text))
			to   := clamp(p.span.end-base, from, len(text))
			bar(&b, s, gutter, "| ")
			for _ in 0..<visual_width(text[:from]) { strings.write_byte(&b, ' ') }
			paint(&b, s.color, .Error if p.primary else .Blue)
			for _ in 0..<max(1, visual_width(text[from:to])) {
				strings.write_byte(&b, '^' if p.primary else '-')
			}
			if p.text != "" {
				fmt.sbprintf(&b, " %s", p.text)
			}
			paint(&b, s.color, .Reset)
			strings.write_byte(&b, '\n')
			_ = i
		}
	}
	if len(d.notes)+len(d.helps) > 0 {
		bar(&b, s, gutter, "|\n")
	}
	for n in d.notes {
		bar(&b, s, gutter, "= ")
		fmt.sbprintf(&b, "note: %s\n", n)
	}
	for h in d.helps {
		bar(&b, s, gutter, "= ")
		fmt.sbprintf(&b, "help: %s\n", h)
	}
	return strings.to_string(b)
}

render_all :: proc(s: ^Sink) -> string {
	b := strings.builder_make()
	for d in s.items {
		strings.write_string(&b, render(s, d))
		strings.write_byte(&b, '\n')
	}
	if n := len(s.items); n > 0 {
		paint(&b, s.color, .Error)
		strings.write_string(&b, "error")
		paint(&b, s.color, .Reset)
		fmt.sbprintf(&b, ": aborting due to %d previous error%s\n", n, "" if n == 1 else "s")
	}
	return strings.to_string(b)
}
