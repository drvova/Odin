// rustc-style multi-span diagnostics. Bottom of the compiler's package tree: it knows nothing
// about Odin syntax, only about byte ranges in named sources.
package diag

import "std:fmt"
import "std:strings"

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
	lines:   [dynamic]int, // byte offset of the start of every line
}

// Names one entry of `Sink.items`, counted from 1. Zero is a repetition that was not recorded.
Diag_Id :: distinct u32

// What it says is kept until the program ends, so it owns no text, and whoever holds a sink next to
// text of its own cannot end up with a borrow into it.
Sink :: struct {
	sources: map[string]Source,
	items:   [dynamic]Diagnostic,
	seen:    map[string]bool,
	count:   int, // of errors, with those that were not recorded for being the same as another
	color:   bool,
	all:     bool, // however many there are
}

add_source :: proc(inout s: Sink, path, display, text: string) {
	lines: [dynamic]int
	append(inout lines, 0)
	for i in 0..<len(text) {
		if text[i] == '\n' { append(inout lines, i+1) }
	}
	s.sources[path] = Source{display, text, lines}
}

// Reports an error, which can be extended with `label`, `note` and `help`. An error identical to an
// earlier one (same code, place and message, as happens when a generic body is checked once per
// instance) is not recorded twice.
error :: proc(inout s: Sink, code: string, span: Span, sink message: String, sink label_text: String = "") -> Diag_Id {
	s.count += 1
	key := fmt.aprintf("%s|%s|%d|%s", code, span.file, span.start, message)
	if key in s.seen { return 0 }
	s.seen[strings.leak(sink key)] = true
	d := Diagnostic{code = code, message = strings.leak(sink message)}
	append(inout d.labels, Label{span, strings.leak(sink label_text), true})
	append(inout s.items, sink d)
	return Diag_Id(len(s.items))
}

// These come after the diagnostic they extend, so that it can be made in their first argument.
label :: proc(d: Diag_Id, inout s: Sink, span: Span, sink text: String) -> Diag_Id {
	if d != 0 && span.file != "" { append(inout s.items[d-1].labels, Label{span, strings.leak(sink text), false}) }
	return d
}

help :: proc(d: Diag_Id, inout s: Sink, sink text: String) -> Diag_Id {
	if d != 0 { append(inout s.items[d-1].helps, strings.leak(sink text)) }
	return d
}

note :: proc(d: Diag_Id, inout s: Sink, sink text: String) -> Diag_Id {
	if d != 0 { append(inout s.items[d-1].notes, strings.leak(sink text)) }
	return d
}

// Takes over what was reported to another sink about the same sources.
absorb :: proc(inout s: Sink, sink more: Sink) {
	s.count += more.count
	for d in more.items {
		key := fmt.aprintf("%s|%s|%d|%s", d.code, d.labels[0].span.file, d.labels[0].span.start, d.message)
		if key in s.seen { continue }
		s.seen[strings.leak(sink key)] = true
		append(inout s.items, clone(d))
	}
}

// How often there was an error, be it the same: what was checked between two counts is right only if they are equal.
error_count :: proc(s: Sink) -> int { return s.count }

Location :: struct {
	line:   int, // 1-based
	column: int, // 1-based, in runes
}

locate :: proc(s: Sink, file: string, offset: int) -> Location {
	if file not_in s.sources { return Location{1, 1} }
	return place(s.sources[file], offset)
}

@(private)
place :: proc(src: Source, offset: int) -> Location {
	line := line_of(src, offset)
	start := src.lines[line]
	return Location{line+1, count_runes(src.text[start:clamp(offset, start, len(src.text))])+1}
}

@(private)
count_runes :: proc(s: string) -> int {
	n := 0
	for at := 0; at < len(s); n += 1 {
		_, size := strings.decode_rune(s[at:])
		at += size
	}
	return n
}

display_path :: proc(s: Sink, file: string) -> string {
	return s.sources[file].display if file in s.sources else file
}

@(private)
line_of :: proc(src: Source, offset: int) -> int {
	lo, hi := 0, len(src.lines)
	for lo+1 < hi {
		mid := (lo + hi) / 2
		if src.lines[mid] <= offset { lo = mid } else { hi = mid }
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
visual_width :: proc(s: string) -> int {
	w := 0
	for at := 0; at < len(s); {
		_, size := strings.decode_rune(s[at:])
		w += TAB if s[at] == '\t' else 1
		at += size
	}
	return w
}

@(private)
Style :: enum { Error, Bold, Blue, Reset }

@(private)
paint :: proc(inout b: strings.Builder, color: bool, style: Style) {
	if !color { return }
	switch style {
	case .Error: strings.write_string(inout b, "\x1b[1;31m")
	case .Bold:  strings.write_string(inout b, "\x1b[1m")
	case .Blue:  strings.write_string(inout b, "\x1b[1;34m")
	case .Reset: strings.write_string(inout b, "\x1b[0m")
	}
}

@(private)
fill :: proc(inout b: strings.Builder, count: int, x: u8) { for _ in 0..<count { strings.write_byte(inout b, x) } }

@(private)
bar :: proc(inout b: strings.Builder, color: bool, gutter: int, mark: string) {
	fill(inout b, gutter+1, ' ')
	paint(inout b, color, .Blue)
	strings.write_string(inout b, mark)
	paint(inout b, color, .Reset)
}

render :: proc(s: Sink, d: Diagnostic) -> String {
	b: strings.Builder
	paint(inout b, s.color, .Error)
	fmt.sbprintf(inout b, "error[%s]", d.code)
	paint(inout b, s.color, .Reset)
	paint(inout b, s.color, .Bold)
	fmt.sbprintf(inout b, ": %s\n", strings.printable(d.message))
	paint(inout b, s.color, .Reset)

	max_line := 1
	files: [dynamic]string
	for l in d.labels {
		if l.span.file in s.sources { max_line = max(max_line, line_of(s.sources[l.span.file], l.span.start)+1) }
		found := false
		for f in files { if f == l.span.file { found = true } }
		if !found { append(inout files, l.span.file) }
	}
	gutter := len(fmt.aprint(max_line))

	for file, file_index in files {
		placed: [dynamic]int // labels
		for l, i in d.labels { if l.span.file == file { append(inout placed, i) } }
		fill(inout b, gutter, ' ')
		paint(inout b, s.color, .Blue)
		strings.write_string(inout b, "--> " if file_index == 0 else "::: ")
		paint(inout b, s.color, .Reset)
		if file not_in s.sources {
			fmt.sbprintf(inout b, "%s\n", strings.printable(file))
			continue
		}
		loc := locate(s, file, d.labels[placed[0]].span.start)
		fmt.sbprintf(inout b, "%s:%d:%d\n", strings.printable(s.sources[file].display), loc.line, loc.column)
		bar(inout b, s.color, gutter, "|\n")

		// Insertion sort by position: label lists are tiny.
		for i in 1..<len(placed) {
			for j := i; j > 0 && d.labels[placed[j]].span.start < d.labels[placed[j-1]].span.start; j -= 1 {
				moved := placed[j]
				placed[j] = placed[j-1]
				placed[j-1] = moved
			}
		}
		render_lines(inout b, s.sources[file], d.labels[:], placed[:], s.color, gutter)
	}
	if len(d.notes)+len(d.helps) > 0 { bar(inout b, s.color, gutter, "|\n") }
	for n in d.notes {
		bar(inout b, s.color, gutter, "= ")
		fmt.sbprintf(inout b, "note: %s\n", strings.printable(n))
	}
	for h in d.helps {
		bar(inout b, s.color, gutter, "= ")
		fmt.sbprintf(inout b, "help: %s\n", strings.printable(h))
	}
	return strings.finish(sink b)
}

// The labelled lines of one file, each followed by its labels, which `order` picks.
@(private)
render_lines :: proc(inout b: strings.Builder, src: Source, labels: []Label, order: []int, color: bool, gutter: int) {
	prev := -1
	cut, rest := 0, 0 // the part of the line that is shown
	for i in order {
		span := labels[i].span
		primary := labels[i].primary
		line := line_of(src, span.start)
		whole := line_text(src, line)
		if line != prev { cut, rest = window(whole, span.start-src.lines[line]) }
		text := whole[cut:rest]
		if line != prev {
			if prev >= 0 && line > prev+1 { strings.write_string(inout b, "...\n") }
			num := fmt.aprint(line + 1)
			paint(inout b, color, .Blue)
			fill(inout b, gutter-len(num), ' ')
			fmt.sbprintf(inout b, "%s | ", num)
			paint(inout b, color, .Reset)
			if cut > 0 { strings.write_string(inout b, "...") }
			shown := strings.printable(text) // each character that it replaces has the width of one
			for at in 0..<len(shown) {
				if shown[at] == '\t' { fill(inout b, TAB, ' ') } else { strings.write_byte(inout b, shown[at]) }
			}
			if rest < len(whole) { strings.write_string(inout b, "...") }
			strings.write_byte(inout b, '\n')
			prev = line
		}
		base := src.lines[line] + cut
		from := clamp(span.start-base, 0, len(text))
		to := clamp(span.end-base, from, len(text))
		bar(inout b, color, gutter, "| ")
		fill(inout b, visual_width(text[:from])+(3 if cut > 0 else 0), ' ')
		paint(inout b, color, .Error if primary else .Blue)
		fill(inout b, max(1, visual_width(text[from:to])), '^' if primary else '-')
		if len(labels[i].text) > 0 { fmt.sbprintf(inout b, " %s", strings.printable(labels[i].text)) }
		paint(inout b, color, .Reset)
		strings.write_byte(inout b, '\n')
	}
}

// Which part of a line to show for a label at `at`: all of it, unless it is one that nobody wrote by hand.
@(private)
window :: proc(line: string, at: int) -> (from, to: int) {
	LONG :: 1000
	if len(line) <= LONG { return 0, len(line) }
	from = clamp(at-LONG/4, 0, len(line))
	to = min(from+LONG, len(line))
	// Not into the middle of a character.
	for from > 0 && line[from]&0xc0 == 0x80 && at-from < LONG { from -= 1 }
	for to < len(line) && to > from && line[to]&0xc0 == 0x80 { to -= 1 }
	return from, to
}

@(private)
MAX_SHOWN :: 1000

render_all :: proc(s: Sink) -> String {
	b: strings.Builder
	for d, i in s.items {
		if i == MAX_SHOWN && !s.all {
			fmt.sbprintf(inout b, "... and %d more\n\n", len(s.items)-i)
			break
		}
		strings.write_string(inout b, render(s, d))
		strings.write_byte(inout b, '\n')
	}
	if n := len(s.items); n > 0 {
		paint(inout b, s.color, .Error)
		strings.write_string(inout b, "error")
		paint(inout b, s.color, .Reset)
		fmt.sbprintf(inout b, ": aborting due to %d previous error%s\n", n, "" if n == 1 else "s")
	}
	return strings.finish(sink b)
}
