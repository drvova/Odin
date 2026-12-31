// The package manager: odin.toml, odin.lock, the git store in ~/.odin/cache, and scaffolding.
// It reports problems as plain `Problem` values so it does not depend on the diagnostic engine,
// which lives in another branch of the compiler's tree.
//
// Every `string` in these structs is permanent: a literal, a part of a file that was read once and
// leaked, or leaked by itself. So they are plain data, and can be copied around.
package pkgman

import "semver"
import "std:fmt"
import "std:fs"
import "std:strings"

Problem :: struct {
	file:       string, // display path of the offending file, "" if there is none
	start, end: int,
	message:    string,
	help:       string,
}

Range :: struct { start, end: int }

Dependency :: struct {
	name:         string, // what it is mounted as
	path:         string,
	git:          string,
	rev:          string,
	req:          string, // the versions that will do, for a package from a registry
	package_name: string, // what the registry calls it
	registry:     string, // "" for the one that applies to the whole manifest
	at:           Range,  // the name
	value:        Range,  // the path or git string
	line:         Range,  // the whole line, including its newline
}

Manifest :: struct {
	found:        bool,
	display:      string,
	text:         string,
	name:         string,
	version:      string,
	description:  string,
	license:      string,
	registry:     string, // "" if there is no [registry]
	dependencies: [dynamic]Dependency,
	deps_end:     int, // offset at which a new dependency line goes; -1 without a [dependencies] table
}

MANIFEST :: "odin.toml"
LOCKFILE :: "odin.lock"

load_manifest :: proc(dir, display: string) -> (m: Manifest, problems: [dynamic]Problem) {
	path := strings.concatenate({dir, "/", MANIFEST})
	if !fs.exists(path) { return Manifest{display = strings.leak(String(display)), deps_end = -1}, nil }
	text, err := fs.read_text(path)
	if err != .None {
		list: [dynamic]Problem
		append(inout list, Problem{message = strings.leak(fmt.aprintf("cannot read `%s`", display))})
		return Manifest{display = strings.leak(String(display)), deps_end = -1}, list
	}
	return read_manifest(strings.leak(sink text), strings.leak(String(display)))
}

// What a manifest with this text would say. Both strings have to be permanent.
read_manifest :: proc(text, display: string) -> (m: Manifest, problems: [dynamic]Problem) {
	out := Manifest{found = true, display = display, text = text, deps_end = -1}
	list: [dynamic]Problem
	parse_manifest(inout out, inout list)
	return out, list
}

// A permanent copy.
@(private)
keep :: proc(s: string) -> string { return strings.leak(String(s)) }

is_valid_name :: proc(s: string) -> bool {
	if s == "" { return false }
	for i in 0..<len(s) {
		switch s[i] {
		case 'a'..='z', 'A'..='Z', '_':
		case '0'..='9': if i == 0 { return false }
		case:           return false
		}
	}
	return true
}

// It owns nothing, so what is read from it does not keep it borrowed.
@(private)
Reader :: struct {
	file: string,
	text: string,
	pos:  int,
	end:  int, // of the current line
}

@(private)
complain :: proc(inout out: [dynamic]Problem, r: Reader, at: Range, sink message: String, help := "") {
	append(inout out, Problem{r.file, at.start, max(at.end, at.start+1), strings.leak(sink message), help})
}

@(private)
skip_space :: proc(inout r: Reader) {
	for r.pos < r.end && (r.text[r.pos] == ' ' || r.text[r.pos] == '\t' || r.text[r.pos] == '\r') { r.pos += 1 }
}

@(private)
read_key :: proc(inout r: Reader) -> (key: string, at: Range, ok: bool) {
	skip_space(inout r)
	if r.pos < r.end && r.text[r.pos] == '"' {
		return read_string(inout r)
	}
	start := r.pos
	loop: for r.pos < r.end {
		switch r.text[r.pos] {
		case 'a'..='z', 'A'..='Z', '0'..='9', '_', '-': r.pos += 1
		case: break loop
		}
	}
	return r.text[start:r.pos], {start, r.pos}, r.pos > start
}

@(private)
read_string :: proc(inout r: Reader) -> (value: string, at: Range, ok: bool) {
	skip_space(inout r)
	start := r.pos
	if r.pos >= r.end || r.text[r.pos] != '"' && r.text[r.pos] != '\'' {
		return "", {start, start+1}, false
	}
	quote := r.text[r.pos]
	r.pos += 1
	b: strings.Builder
	for r.pos < r.end && r.text[r.pos] != quote {
		c := r.text[r.pos]
		if c == '\\' && quote == '"' && r.pos+1 < r.end {
			r.pos += 1
			switch r.text[r.pos] {
			case 'n': c = '\n'
			case 't': c = '\t'
			case:     c = r.text[r.pos]
			}
		}
		strings.write_byte(inout b, c)
		r.pos += 1
	}
	if r.pos >= r.end { return "", {start, r.end}, false }
	r.pos += 1
	return strings.leak(strings.finish(sink b)), {start, r.pos}, true
}

@(private)
expect_byte :: proc(inout r: Reader, c: u8) -> bool {
	skip_space(inout r)
	if r.pos < r.end && r.text[r.pos] == c {
		r.pos += 1
		return true
	}
	return false
}

@(private)
at_line_end :: proc(inout r: Reader) -> bool {
	skip_space(inout r)
	return r.pos >= r.end || r.text[r.pos] == '#'
}

@(private)
next_line :: proc(inout r: Reader) -> (line: Range, ok: bool) {
	start := r.end + 1 // `end` starts out as -1
	if start >= len(r.text) { return {}, false }
	r.pos = start
	i := strings.index_byte(r.text[start:], '\n')
	r.end = start+i if i >= 0 else len(r.text)
	return {start, min(r.end+1, len(r.text))}, true
}

// The TOML subset manifests use: tables, `key = "string"` and `key = { k = "v", ... }`.
@(private)
parse_manifest :: proc(inout m: Manifest, inout out: [dynamic]Problem) {
	r := Reader{file = m.display, text = m.text, end = -1}
	section := ""
	keys: map[String]bool
	for {
		line, more := next_line(inout r)
		if !more { break }
		if at_line_end(inout r) { continue }
		if expect_byte(inout r, '[') {
			key, at, ok := read_key(inout r)
			if !ok || !expect_byte(inout r, ']') || !at_line_end(inout r) {
				complain(inout out, r, line, String("malformed table header"))
				continue
			}
			section = key
			switch key {
			case "package", "registry":
			case "dependencies": m.deps_end = line.end
			case: complain(inout out, r, at, fmt.aprintf("unknown table `[%s]`", key), "expected [package], [dependencies] or [registry]")
			}
			continue
		}
		key, at, ok := read_key(inout r)
		if !ok || !expect_byte(inout r, '=') {
			complain(inout out, r, line, String("expected `key = value`"))
			continue
		}
		once := fmt.aprintf("%s.%s", section, key)
		if keys[once] && section != "dependencies" { complain(inout out, r, at, fmt.aprintf("`%s` is there twice", key)) }
		keys[once] = true
		switch section {
		case "package":
			value, value_at, value_ok := read_string(inout r)
			if !value_ok || !at_line_end(inout r) {
				complain(inout out, r, value_at, String("expected a string"))
				continue
			}
			switch key {
			case "name":
				m.name = value
				if !is_valid_name(value) {
					complain(inout out, r, value_at, fmt.aprintf("`%s` is not a valid package name", value), "use letters, digits and `_`, not starting with a digit")
				}
			case "version":     m.version = value
			case "description": m.description = value
			case "license":     m.license = value
			case "authors":
			case: complain(inout out, r, at, fmt.aprintf("unknown key `%s` in [package]", key))
			}
		case "registry":
			value, value_at, value_ok := read_string(inout r)
			if !value_ok || !at_line_end(inout r) {
				complain(inout out, r, value_at, String("expected a string"))
				continue
			}
			if key != "url" {
				complain(inout out, r, at, fmt.aprintf("unknown key `%s` in [registry]", key), "expected `url`")
				continue
			}
			m.registry = read_registry(r, value, value_at, inout out)
		case "dependencies":
			dep := Dependency{name = key, at = at, line = line}
			if !is_valid_name(key) {
				complain(inout out, r, at, fmt.aprintf("`%s` is not a valid dependency name", key), "use letters, digits and `_`, not starting with a digit")
			}
			parse_dependency(inout r, inout dep, inout out)
			for other in m.dependencies {
				if other.name == key { complain(inout out, r, at, fmt.aprintf("dependency `%s` is declared twice", key)) }
			}
			append(inout m.dependencies, dep)
			m.deps_end = line.end
		case:
			complain(inout out, r, at, String("key outside of a table"), "start the file with [package]")
		}
	}
}

@(private)
read_registry :: proc(r: Reader, value: string, at: Range, inout out: [dynamic]Problem) -> string {
	url, err := registry_url(value)
	if err != "" { complain(inout out, r, at, sink err) }
	return url
}

@(private)
parse_dependency :: proc(inout r: Reader, inout dep: Dependency, inout out: [dynamic]Problem) {
	FORM :: "write `name = \"version\"`, `name = { path = \"dir\" }` or `name = { git = \"url\", rev = \"commit, tag or branch\" }`"
	dep.package_name = dep.name
	skip_space(inout r)
	if r.pos < r.end && (r.text[r.pos] == '"' || r.text[r.pos] == '\'') {
		value, at, ok := read_string(inout r)
		dep.value = at
		if !ok || !at_line_end(inout r) { complain(inout out, r, at, String("expected a string"), FORM) } else { read_requirement(inout dep, r, value, at, inout out) }
		return
	}
	if !expect_byte(inout r, '{') {
		complain(inout out, r, {r.pos, r.end}, fmt.aprintf("dependency `%s` needs a source", dep.name), FORM)
		return
	}
	version, version_at, has_version := "", Range{}, false
	keys: map[string]bool
	for !expect_byte(inout r, '}') {
		key, at, ok := read_key(inout r)
		if !ok || !expect_byte(inout r, '=') {
			complain(inout out, r, {r.pos, r.end}, String("malformed inline table"), FORM)
			return
		}
		value, value_at, value_ok := read_string(inout r)
		if !value_ok {
			complain(inout out, r, value_at, String("expected a string"), FORM)
			return
		}
		if keys[key] { complain(inout out, r, at, fmt.aprintf("`%s` is there twice", key), FORM) }
		keys[key] = true
		switch key {
		case "path":     dep.path, dep.value = value, value_at
		case "git":      dep.git, dep.value = value, value_at
		case "rev":      dep.rev = value
		case "version":  version, version_at, has_version = value, value_at, true
		case "registry": dep.registry = read_registry(r, value, value_at, inout out)
		case "package":
			dep.package_name = value
			if !is_registry_name(value) { complain(inout out, r, value_at, fmt.aprintf("`%s` cannot be the name of a package in a registry", value)) }
		case: complain(inout out, r, at, fmt.aprintf("unknown key `%s`", key), FORM)
		}
		if !expect_byte(inout r, ',') {
			if !expect_byte(inout r, '}') { complain(inout out, r, {r.pos, r.end}, String("malformed inline table"), FORM) }
			break
		}
	}
	switch {
	case dep.path != "" && dep.git != "", dep.path == "" && dep.git == "" && !has_version:
		complain(inout out, r, dep.at, fmt.aprintf("dependency `%s` needs exactly one of `version`, `path` and `git`", dep.name), FORM)
	case dep.path == "" && dep.git == "":
		dep.value = version_at
		read_requirement(inout dep, r, version, version_at, inout out)
		if dep.rev != "" { complain(inout out, r, dep.at, String("`rev` is only for a `git` dependency"), FORM) }
	case dep.registry != "", dep.package_name != dep.name:
		complain(inout out, r, dep.at, String("`registry` and `package` are only for a dependency with nothing but a `version`"), FORM)
	}
	if !at_line_end(inout r) { complain(inout out, r, {r.pos, r.end}, String("unexpected text after the dependency")) }
}

@(private)
quote :: proc(s: string) -> String {
	b: strings.Builder
	strings.write_byte(inout b, '"')
	for i in 0..<len(s) {
		switch s[i] {
		case '"', '\\': strings.write_byte(inout b, '\\'); strings.write_byte(inout b, s[i])
		case '\n':      strings.write_string(inout b, "\\n")
		case '\t':      strings.write_string(inout b, "\\t")
		case:           strings.write_byte(inout b, s[i])
		}
	}
	strings.write_byte(inout b, '"')
	return strings.finish(sink b)
}

@(private)
read_requirement :: proc(inout dep: Dependency, r: Reader, value: string, at: Range, inout out: [dynamic]Problem) {
	dep.req = value
	if !semver.is_requirement(value) {
		complain(inout out, r, at, fmt.aprintf("`%s` is not a requirement on a version", value), "such as `1.2.3`, `~1.2`, `=1.2.3` or `>=1.2, <3`")
	} else if !is_registry_name(dep.package_name) {
		complain(inout out, r, dep.at, fmt.aprintf("`%s` cannot be the name of a package in a registry", dep.package_name), "use lowercase letters, digits and `_`, or name the package with `package = \"...\"`")
	}
}

// Edits work on the text, so comments and formatting survive.
with_dependency :: proc(m: Manifest, dep: Dependency) -> String {
	line: String
	switch {
	case dep.req != "":
		b := strings.builder_make()
		fmt.sbprintf(inout b, "%s = ", dep.name)
		if dep.registry == "" && dep.package_name == dep.name {
			fmt.sbprintf(inout b, "%s\n", quote(dep.req))
		} else {
			fmt.sbprintf(inout b, "{{ version = %s", quote(dep.req))
			if dep.package_name != dep.name { fmt.sbprintf(inout b, ", package = %s", quote(dep.package_name)) }
			if dep.registry != "" { fmt.sbprintf(inout b, ", registry = %s", quote(dep.registry)) }
			strings.write_string(inout b, " }\n")
		}
		line = strings.finish(sink b)
	case dep.path != "": line = strings.concatenate({dep.name, " = { path = ", quote(dep.path), " }\n"})
	case dep.rev != "":  line = strings.concatenate({dep.name, " = { git = ", quote(dep.git), ", rev = ", quote(dep.rev), " }\n"})
	case: line = strings.concatenate({dep.name, " = { git = ", quote(dep.git), " }\n"})
	}
	for old in m.dependencies {
		if old.name == dep.name {
			return strings.concatenate({m.text[:old.line.start], line, m.text[old.line.end:]})
		}
	}
	if m.deps_end < 0 {
		gap := "" if m.text == "" || strings.has_suffix(m.text, "\n") else "\n"
		return strings.concatenate({m.text, gap, "\n[dependencies]\n", line})
	}
	gap := "" if strings.has_suffix(m.text[:m.deps_end], "\n") else "\n"
	return strings.concatenate({m.text[:m.deps_end], gap, line, m.text[m.deps_end:]})
}

without_dependency :: proc(m: Manifest, name: string) -> (text: String, found: bool) {
	for old in m.dependencies {
		if old.name == name {
			return strings.concatenate({m.text[:old.line.start], m.text[old.line.end:]}), true
		}
	}
	return String(m.text), false
}
