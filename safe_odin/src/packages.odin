package main

import "backend"
import "core:fmt"
import "core:os"
import "core:strings"
import "pkgman"

// The package manager and the tree resolver are separate branches of the compiler's own tree and
// cannot see each other; this file is where they meet.
Packages :: struct {
	sink:    ^backend.Sink,
	root:    string, // directory of the root manifest
	lock:    [dynamic]pkgman.Locked,
	used:    [dynamic]pkgman.Locked,
	refresh: bool, // `odin update`: ignore existing pins
	only:    string, // `odin update <pkg>`: refresh just this dependency
	quiet:   bool,
}

report_problems :: proc(sink: ^backend.Sink, problems: []pkgman.Problem, text: string) {
	for p in problems {
		if p.file != "" { backend.add_source(sink, p.file, p.file, text) }
		d := backend.error(sink, "E0002", {p.file, p.start, p.end}, p.message)
		if p.help != "" { backend.help(d, sink, p.help) }
	}
}

open_packages :: proc(sink: ^backend.Sink, root, display: string) -> (p: ^Packages, ok: bool) {
	p = new(Packages)
	p.sink, p.root = sink, root
	path := fmt.aprintf("%s/%s", display, pkgman.LOCKFILE)
	problems: [dynamic]pkgman.Problem
	p.lock, problems = pkgman.load_lock(root, path)
	if len(problems) > 0 {
		data, _ := os.read_entire_file(fmt.aprintf("%s/%s", root, pkgman.LOCKFILE), context.allocator)
		report_problems(sink, problems[:], string(data))
	}
	return p, len(problems) == 0
}

adapt_manifest :: proc(user: rawptr, dir, display: string) -> (out: backend.Manifest, ok: bool) {
	p := (^Packages)(user)
	m, problems := pkgman.load_manifest(dir, display)
	if m.found { backend.add_source(p.sink, display, display, m.text) }
	report_problems(p.sink, problems[:], m.text)
	deps := make([]backend.Dependency, len(m.dependencies))
	for d, i in m.dependencies {
		deps[i] = {
			name = d.name, path = d.path, is_git = d.git != "", index = i,
			name_span = {display, d.at.start, d.at.end},
			path_span = {display, d.value.start, d.value.end},
		}
	}
	return {found = m.found, name = m.name, dependencies = deps, data = new_clone(m)}, len(problems) == 0
}

adapt_fetch :: proc(user: rawptr, manifest: backend.Manifest, dep: backend.Dependency, mount: string) -> (dir: string, ok: bool) {
	p := (^Packages)(user)
	want := (^pkgman.Manifest)(manifest.data).dependencies[dep.index]
	fail :: proc(p: ^Packages, dep: backend.Dependency, err: string) {
		backend.error(p.sink, "E0463", dep.path_span, fmt.aprintf("cannot fetch package `%s`: %s", dep.name, err), "required here")
	}
	pinned: Maybe(pkgman.Locked)
	refresh := p.refresh && (p.only == "" || p.only == want.name)
	if !refresh {
		for e in p.lock {
			if e.mount == mount && e.git == want.git && e.rev == want.rev { pinned = e }
		}
	}
	entry, have := pinned.?
	if !have {
		if !p.quiet { status("Fetching", fmt.tprintf("%s (%s)", want.name, want.git)) }
		err: string
		entry, err = pkgman.fetch_git(want.git, want.rev, refresh)
		if err != "" {
			fail(p, dep, err)
			return
		}
		entry.mount = mount
	}
	err: string
	dir, err = pkgman.materialize(entry)
	if err != "" {
		fail(p, dep, err)
		return
	}
	append(&p.used, entry)
	return dir, true
}

// What odin.lock should hold after a build: what was used, the pins of dependencies that are declared
// but not imported at the moment, and the pins below anything that was not loaded.
locked_after :: proc(p: ^Packages, tree: ^backend.Tree) -> []pkgman.Locked {
	out: [dynamic]pkgman.Locked
	append(&out, ..p.used[:])
	has :: proc(list: []pkgman.Locked, mount: string) -> bool {
		for e in list { if e.mount == mount { return true } }
		return false
	}
	loaded: map[string]bool
	for pkg in tree.order { if pkg.parent != nil { loaded[backend.mount_path(pkg.parent, pkg.path[len(pkg.path)-1])] = true } }
	for pkg in tree.order {
		for d in pkg.manifest.dependencies {
			mount := backend.mount_path(pkg, d.name)
			refreshed := p.refresh && (p.only == "" || p.only == d.name)
			if loaded[mount] || refreshed { continue }
			want := (^pkgman.Manifest)(pkg.manifest.data).dependencies[d.index]
			if d.is_git && !has(p.used[:], mount) {
				declared := false
				for e in p.lock {
					if e.mount != mount || e.git != want.git || e.rev != want.rev { continue }
					append(&out, e)
					declared = true
				}
				if !declared { continue }
			}
			below := fmt.aprintf("%s.", mount)
			for e in p.lock { if strings.has_prefix(e.mount, below) && !has(out[:], e.mount) { append(&out, e) } }
		}
	}
	return out[:]
}

run_add :: proc(root, spec, name: string) -> int {
	dep, err := pkgman.parse_spec(spec)
	if name != "" && (err == "" || dep.name != name) {
		if pkgman.is_valid_name(name) {
			dep.name = name
			if dep.git != "" || dep.path != "" { err = "" }
		} else {
			err = fmt.tprintf("`%s` is not a valid dependency name", name)
		}
	}
	if err != "" { return fail(err) }
	return edit_manifest(root, proc(m: ^pkgman.Manifest, user: rawptr) -> (string, string) {
		return pkgman.with_dependency(m^, (^pkgman.Dependency)(user)^), ""
	}, &dep, "Adding", dep.name)
}

run_remove :: proc(root, name: string) -> int {
	name := name
	return edit_manifest(root, proc(m: ^pkgman.Manifest, user: rawptr) -> (string, string) {
		text, found := pkgman.without_dependency(m^, (^string)(user)^)
		return text, "" if found else fmt.tprintf("`%s` is not a dependency of this package", (^string)(user)^)
	}, &name, "Removing", name)
}

// Rewrites odin.toml, resolves the new tree, and restores both files if that fails.
@(private)
edit_manifest :: proc(root: string, edit: proc(m: ^pkgman.Manifest, user: rawptr) -> (string, string), user: rawptr, verb, name: string) -> int {
	path := fmt.aprintf("%s/%s", root, pkgman.MANIFEST)
	m, problems := pkgman.load_manifest(root, path)
	if !m.found { return fail(fmt.tprintf("no %s in `%s`; run `odin init` first", pkgman.MANIFEST, root)) }
	if len(problems) > 0 { return fail(fmt.tprintf("%s: %s", path, problems[0].message)) }
	text, err := edit(&m, user)
	if err != "" { return fail(err) }
	if os.write_entire_file(path, text) != nil { return fail(fmt.tprintf("cannot write `%s`", path)) }
	status(verb, name)
	if code := resolve_and_lock(root, false, ""); code != 0 {
		_ = os.write_entire_file(path, m.text)
		return code
	}
	return 0
}

// Resolves every dependency of every package in the tree, imported or not, and rewrites odin.lock.
resolve_and_lock :: proc(root: string, refresh: bool, only: string) -> int {
	s := open_session(root, {}) or_else nil
	if s == nil { return 1 }
	s.packages.refresh, s.packages.only = refresh, only
	tree, _ := load_tree(s)
	seen := false
	for p in tree.order {
		for d in p.manifest.dependencies {
			seen ||= d.name == only
			if !d.is_git { continue }
			mount := backend.mount_path(p, d.name)
			done := false
			for u in s.packages.used { done ||= u.mount == mount }
			if !done { adapt_fetch(s.packages, p.manifest, d, mount) }
		}
	}
	if only != "" && !seen { return fail(fmt.tprintf("no dependency named `%s` in the tree", only)) }
	if finish(s) != 0 { return 1 }
	if !pkgman.save_lock(root, locked_after(s.packages, tree)) { return fail("cannot write odin.lock") }
	return 0
}
