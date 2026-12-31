package pkgman

import "semver"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// One pinned dependency, from git or from a registry, keyed by where it is mounted in the tree: two branches may pin
// different versions of the same package.
Locked :: struct {
	mount:    string,
	git:      string,
	rev:      string, // as requested in the manifest: a revision, or a requirement on the version
	commit:   string,
	registry: string,
	name:     string, // in the registry
	version:  string,
	checksum: string, // of the archive
	sha256:   string, // of the tree
}

// What a manifest asks for, in the shape of what the lockfile says about it. `registry` is for a dependency that names none.
wanted :: proc(d: Dependency, registry: string) -> Locked {
	if d.git != "" { return Locked{git = d.git, rev = d.rev} }
	return Locked{rev = d.req, registry = d.registry if d.registry != "" else registry, name = d.package_name}
}

// Whether a pin is an answer to what is asked for.
answers :: proc(pin, want: Locked) -> bool {
	return pin.git == want.git && pin.rev == want.rev && pin.registry == want.registry && pin.name == want.name
}

// Where a package comes from, for a message.
source_of :: proc(e: Locked) -> string { return e.git if e.git != "" else e.registry }

load_lock :: proc(dir, display: string) -> (entries: [dynamic]Locked, problems: [dynamic]Problem) {
	list: [dynamic]Locked
	out: [dynamic]Problem
	path := strings.concatenate({dir, "/", LOCKFILE})
	if !fs.exists(path) { return list, out }
	text, err := fs.read_text(path)
	if err != .None {
		append(inout out, Problem{message = strings.leak(fmt.aprintf("cannot read `%s`", display))})
		return list, out
	}
	heads: [dynamic]Range
	keys: map[String]bool // by the number of the entry
	with_root := false    // version 1 put the root package's name in front of each mount
	r := Reader{file = keep(display), text = strings.leak(sink text), end = -1}
	for {
		line, more := next_line(inout r)
		if !more { break }
		if at_line_end(inout r) { continue }
		if strings.trim_space(r.text[line.start:line.end]) == "[[package]]" {
			append(inout list, Locked{})
			append(inout heads, line)
			continue
		}
		key, at, ok := read_key(inout r)
		if !ok || !expect_byte(inout r, '=') {
			complain(inout out, r, line, String("malformed lockfile"), "restore it from version control, or delete it and run `odin update`")
			break
		}
		if len(list) == 0 {
			skip_space(inout r)
			version := strings.trim_space(r.text[r.pos:r.end])
			with_root = version == "1"
			if key != "version" || version != "1" && version != "2" {
				complain(inout out, r, at, String("unsupported lockfile version"))
				break
			}
			continue
		}
		value, value_at, value_ok := read_string(inout r)
		last := len(list) - 1
		once := fmt.aprintf("%d %s", last, key)
		if keys[once] { complain(inout out, r, at, fmt.aprintf("`%s` is there twice", key)) }
		keys[once] = true
		switch key {
		case "mount":      list[last].mount = value[strings.index_byte(value, '.')+1:] if with_root else value
		case "git":        list[last].git = value
		case "rev", "req": list[last].rev = value
		case "registry":
			url, err := registry_url(value)
			list[last].registry = url
			value_ok &&= err == ""
		case "name":
			list[last].name = value
			value_ok &&= is_registry_name(value)
		case "version":
			list[last].version = value
			if _, valid := semver.parse(value); !valid { value_ok = false }
		case "checksum":
			list[last].checksum = value
			value_ok &&= is_hex(value) && len(value) == 64
		case "commit":
			list[last].commit = value
			value_ok &&= is_hex(value) && (len(value) == 40 || len(value) == 64)
		case "sha256":
			list[last].sha256 = value
			value_ok &&= is_hex(value) && len(value) == 64
		case: value_ok = false
		}
		if value_ok && !at_line_end(inout r) { value_ok, value_at = false, line }
		if !value_ok { complain(inout out, r, value_at, fmt.aprintf("invalid `%s` in the lockfile", key)) }
	}
	mounts: map[string]bool
	for e, i in list {
		if len(out) > 0 { break }
		if mounts[e.mount] { complain(inout out, r, heads[i], fmt.aprintf("two entries for `%s` in the lockfile", e.mount), "restore it from version control, or delete it and run `odin update`") }
		mounts[e.mount] = true
		if v, valid := semver.parse(e.version); e.registry != "" && valid && !semver.meets(v, e.rev) {
			complain(inout out, r, heads[i], fmt.aprintf("version %s of `%s` in the lockfile does not meet `%s`", e.version, e.name, e.rev), "restore it from version control, or delete it and run `odin update`")
		}
		if e.mount == "" || e.sha256 == "" || !(is_from_git(e) || is_from_registry(e)) {
			complain(inout out, r, heads[i], String("incomplete entry in the lockfile"), "restore it from version control, or delete it and run `odin update`")
		}
	}
	return list, out
}

@(private)
is_from_git :: proc(e: Locked) -> bool { return e.git != "" && e.commit != "" && e.registry == "" && e.name == "" && e.version == "" && e.checksum == "" }

@(private)
is_from_registry :: proc(e: Locked) -> bool { return e.registry != "" && e.name != "" && e.version != "" && e.checksum != "" && e.git == "" && e.commit == "" }

// These strings become names in the cache names in the cache, so nothing but hex may get through.
@(private)
is_hex :: proc(s: string) -> bool {
	for i in 0..<len(s) {
		switch s[i] {
		case '0'..='9', 'a'..='f':
		case: return false
		}
	}
	return len(s) > 0
}

save_lock :: proc(dir: string, entries: []Locked) -> bool {
	path := strings.concatenate({dir, "/", LOCKFILE})
	if len(entries) == 0 {
		return !fs.exists(path) || fs.remove(path) == .None
	}
	sorted: [dynamic]Locked
	for e in entries {
		append(inout sorted, e)
		for i := len(sorted) - 1; i > 0 && sorted[i].mount < sorted[i-1].mount; i -= 1 {
			held := sorted[i]
			sorted[i] = sorted[i-1]
			sorted[i-1] = held
		}
	}
	b: strings.Builder
	strings.write_string(inout b, "# Generated by `odin`. Commit this file; do not edit it by hand.\nversion = 2\n")
	for e in sorted {
		fmt.sbprintf(inout b, "\n[[package]]\nmount = %s\n", quote(e.mount))
		if e.git != "" {
			fmt.sbprintf(inout b, "git = %s\n", quote(e.git))
			if e.rev != "" { fmt.sbprintf(inout b, "rev = %s\n", quote(e.rev)) }
			fmt.sbprintf(inout b, "commit = %s\n", quote(e.commit))
		} else {
			fmt.sbprintf(inout b, "registry = %s\nname = %s\nreq = %s\n", quote(e.registry), quote(e.name), quote(e.rev))
			fmt.sbprintf(inout b, "version = %s\nchecksum = %s\n", quote(e.version), quote(e.checksum))
		}
		fmt.sbprintf(inout b, "sha256 = %s\n", quote(e.sha256))
	}
	text := strings.finish(sink b)
	return fs.replace_text(path, fmt.aprintf("%s.tmp%d", path, os.get_pid()), text) == .None
}
