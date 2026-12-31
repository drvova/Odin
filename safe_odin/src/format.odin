package main

import "backend"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// `odin fmt`: the files it was given, and every `.odin` file in the directories.
Formatting :: struct {
	check:   bool,
	files:   map[String]bool, // that are done, by their canonical path
	changed: int,
	failed:  bool,
}

format :: proc(paths: []string, check: bool) -> int {
	f := Formatting{check = check}
	for path in paths { format_named(inout f, path) }
	if f.failed { return 1 }
	if check && f.changed > 0 { return fail(fmt.aprintf("%d %s not formatted; run `odin fmt`", f.changed, "file is" if f.changed == 1 else "files are")) }
	return 0
}

// Something that somebody named. Links on the way there must not lead out of the project it seems to be in.
format_named :: proc(inout f: Formatting, path: string) {
	full, err := fs.absolute(path)
	if err != .None {
		refuse(inout f, path, "there is no such file or directory")
		return
	}
	way_out := leaves_project(path, full)
	if way_out != "" {
		refuse(inout f, path, fmt.aprintf("a link leads out of the project in `%s`", way_out))
		return
	}
	#partial switch fs.kind(full) {
	case .Directory: format_directory(inout f, full, project_of(full), backend.normalize(path))
	case .File:      format_file(inout f, full, path)
	case:            refuse(inout f, path, "neither a file nor a directory")
	}
}

refuse :: proc(inout f: Formatting, path, why: string) {
	fail(fmt.aprintf("cannot format `%s`: %s", path, why))
	f.failed = true
}

is_within :: proc(path, dir: string) -> bool {
	return path == dir || strings.has_prefix(path, dir) && (strings.has_suffix(dir, "/") || path[len(dir)] == '/')
}

has_manifest :: proc(dir: string) -> bool { return fs.is_file(fs.join(dir, "odin.toml")) }

// The outermost directory around `path` that is a package, or `path` itself.
project_of :: proc(path: string) -> string {
	found := path
	at := path
	for {
		if has_manifest(at) { found = at }
		up := fs.dir(at)
		if len(up) >= len(at) || up == "." { return found }
		at = up
	}
}

// Going by the names in `path`: the project that it is in, if `full`, where it really leads, is not. Else "".
leaves_project :: proc(path, full: string) -> String {
	name := backend.normalize(path)
	at := name[:]
	for {
		up := fs.dir(at)
		if up == at || up == "." || strings.has_suffix(up, "..") { break }
		at = up
		if !has_manifest(at) { continue }
		project, err := fs.absolute(at)
		if err == .None && !is_within(full, project) { return project }
	}
	is_relative := !strings.has_prefix(name, "/") && !strings.has_prefix(name, "..") && !(len(name) > 1 && name[1] == ':')
	if !is_relative && fs.link_kind(name) != .Symlink { return "" }
	from, _ := fs.absolute("." if is_relative else fs.dir(name))
	project := project_of(from)
	if is_within(full, project) { return "" }
	return clone(project)
}

// `full` is where the directory really is, and `display` what to call it.
format_directory :: proc(inout f: Formatting, full, project, display: string) {
	entries, err := fs.read_directory(full)
	if err != .None {
		refuse(inout f, display, "it cannot be read")
		return
	}
	is_package := has_manifest(full)
	for e in entries {
		if strings.has_prefix(e.name, ".") || is_package && e.name == "build" { continue } // hidden, or the compiler's own
		path := fs.join(full, e.name)
		shown := fs.join("" if display == "." else display, e.name)
		#partial switch e.kind {
		case .Directory: format_directory(inout f, path, project, shown)
		case .File:      if strings.has_suffix(e.name, ".odin") { format_file(inout f, path, shown) }
		case .Symlink:
			// What it leads to inside of the project has its turn under its own name.
			target, broken := fs.absolute(path)
			if broken != .None || is_within(target, project) { continue }
			if fs.is_dir(target) || strings.has_suffix(e.name, ".odin") {
				refuse(inout f, shown, fmt.aprintf("it is a link that leads out of the project in `%s`", project))
			}
		}
	}
}

format_file :: proc(inout f: Formatting, full, display: string) {
	if f.files[full] { return }
	f.files[clone(full)] = true
	src, err := fs.read_text(full)
	if err != .None {
		refuse(inout f, display, "it cannot be read")
		return
	}
	sink := make_sink()
	text, ok := backend.format(inout sink, full, display, src)
	if !ok {
		finish(sink)
		f.failed = true
		return
	}
	if src == text { return }
	f.changed += 1
	if f.check {
		fmt.println(display)
		return
	}
	if fs.replace_text(full, fmt.aprintf("%s.tmp%d", full, os.get_pid()), text) != .None {
		refuse(inout f, display, "it cannot be written")
		return
	}
	status("Formatted", display)
}
