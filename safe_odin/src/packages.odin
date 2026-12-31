package main

import "backend"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:strings"

// The package manager and the tree resolver are separate branches of the compiler's own tree and
// cannot see each other; this file is where they meet. Every `string` in here is permanent.
Packages :: struct {
	root:      string, // directory of the root manifest
	manifests: [dynamic]pkgman.Manifest, // by `backend.Manifest.index`
	lock:      [dynamic]pkgman.Locked,
	used:      [dynamic]pkgman.Locked,
	refresh:   bool,   // `odin update`: ignore existing pins
	only:      string, // `odin update <pkg>`: refresh just this dependency
}

report_problems :: proc(inout sink: backend.Sink, problems: []pkgman.Problem, text: string) {
	for p in problems {
		if p.file != "" { backend.add_source(inout sink, p.file, p.file, text) }
		d := backend.error(inout sink, "E0002", {p.file, p.start, p.end}, String(p.message))
		if p.help != "" { backend.help(d, inout sink, String(p.help)) }
	}
}

open_packages :: proc(inout sink: backend.Sink, root, display: string) -> (packages: Packages, ok: bool) {
	lock, problems := pkgman.load_lock(root, strings.leak(fmt.aprintf("%s/%s", display, pkgman.LOCKFILE)))
	if len(problems) > 0 {
		text, _ := fs.read_text(fmt.aprintf("%s/%s", root, pkgman.LOCKFILE))
		report_problems(inout sink, problems[:], strings.leak(sink text))
	}
	return Packages{root = strings.leak(String(root)), lock = lock}, len(problems) == 0
}

adapt_manifest :: proc(inout p: Packages, inout sink: backend.Sink, dir, display: string) -> (manifest: backend.Manifest, ok: bool) {
	m, problems := pkgman.load_manifest(dir, display)
	if m.found { backend.add_source(inout sink, m.display, m.display, m.text) }
	report_problems(inout sink, problems[:], m.text)
	out := backend.Manifest{found = m.found, name = m.name, index = len(p.manifests)}
	for d, i in m.dependencies {
		append(inout out.dependencies, backend.Dependency{
			name = d.name, path = d.path, is_git = d.git != "", index = i,
			name_span = {m.display, d.at.start, d.at.end},
			path_span = {m.display, d.value.start, d.value.end},
		})
	}
	append(inout p.manifests, sink m)
	return out, len(problems) == 0
}

adapt_fetch :: proc(inout p: Packages, inout sink: backend.Sink, manifest: int, dep: backend.Dependency, mount: string) -> (dir: string, ok: bool) {
	fail :: proc(inout to: backend.Sink, dep: backend.Dependency, sink why: String) {
		backend.error(inout to, "E0463", dep.path_span, fmt.aprintf("cannot fetch package `%s`: %s", dep.name, why), "required here")
	}
	want := p.manifests[manifest].dependencies[dep.index]
	entry: pkgman.Locked
	pinned := false
	refresh := p.refresh && (p.only == "" || p.only == want.name)
	if !refresh {
		for e in p.lock {
			if e.mount == mount && e.git == want.git && e.rev == want.rev { entry, pinned = e, true }
		}
	}
	if !pinned {
		status("Fetching", fmt.aprintf("%s (%s)", want.name, want.git))
		got, err := pkgman.fetch_git(want.git, want.rev, refresh)
		if err != "" {
			fail(inout sink, dep, sink err)
			return "", false
		}
		entry = got
		entry.mount = strings.leak(String(mount))
	}
	store, err := pkgman.materialize(entry)
	if err != "" {
		fail(inout sink, dep, sink err)
		return "", false
	}
	append(inout p.used, entry)
	return strings.leak(sink store), true
}

// What odin.lock should hold after a build: what was used, the pins of dependencies that are declared
// but not imported at the moment, and the pins below anything that was not loaded.
locked_after :: proc(p: Packages, tree: backend.Tree) -> [dynamic]pkgman.Locked {
	out := clone(p.used)
	has :: proc(list: []pkgman.Locked, mount: string) -> bool {
		for e in list { if e.mount == mount { return true } }
		return false
	}
	loaded: map[String]bool
	for id in tree.order {
		path := tree.packages[id].path[:]
		if tree.packages[id].parent != 0 { loaded[backend.mount_path(tree, tree.packages[id].parent, path[len(path)-1])] = true }
	}
	for id in tree.order {
		manifest := tree.packages[id].manifest.index
		for d in tree.packages[id].manifest.dependencies {
			mount := backend.mount_path(tree, id, d.name)
			refreshed := p.refresh && (p.only == "" || p.only == d.name)
			if mount in loaded || refreshed { continue }
			want := p.manifests[manifest].dependencies[d.index]
			if d.is_git && !has(p.used[:], mount) {
				declared := false
				for e in p.lock {
					if e.mount != mount || e.git != want.git || e.rev != want.rev { continue }
					append(inout out, e)
					declared = true
				}
				if !declared { continue }
			}
			below := fmt.aprintf("%s.", mount)
			for e in p.lock { if strings.has_prefix(e.mount, below) && !has(out[:], e.mount) { append(inout out, e) } }
		}
	}
	return out
}

run_add :: proc(root, spec, name: string) -> int {
	dep, err := pkgman.parse_spec(spec)
	if name != "" && (err == "" || dep.name != name) {
		if !pkgman.is_valid_name(name) { return fail(fmt.aprintf("`%s` is not a valid dependency name", name)) }
		dep.name = name
		if dep.git != "" || dep.path != "" { err = String{} }
	}
	if err != "" { return fail(err) }
	m, ok := open_manifest(root)
	if !ok { return 1 }
	return replace_manifest(root, m, pkgman.with_dependency(m, dep), "Adding", dep.name)
}

run_remove :: proc(root, name: string) -> int {
	m, ok := open_manifest(root)
	if !ok { return 1 }
	text, found := pkgman.without_dependency(m, name)
	if !found { return fail(fmt.aprintf("`%s` is not a dependency of this package", name)) }
	return replace_manifest(root, m, text, "Removing", name)
}

// The manifest an edit starts from, or a message why there is none.
@(private)
open_manifest :: proc(root: string) -> (manifest: pkgman.Manifest, ok: bool) {
	path := strings.leak(fmt.aprintf("%s/%s", root, pkgman.MANIFEST))
	m, problems := pkgman.load_manifest(root, path)
	if !m.found {
		fail(fmt.aprintf("no %s in `%s`; run `odin init` first", pkgman.MANIFEST, root))
		return m, false
	}
	if len(problems) > 0 {
		fail(fmt.aprintf("%s: %s", path, problems[0].message))
		return m, false
	}
	return m, true
}

// Rewrites odin.toml, resolves the new tree, and restores both files if that fails.
@(private)
replace_manifest :: proc(root: string, old: pkgman.Manifest, text, verb, name: string) -> int {
	path := fmt.aprintf("%s/%s", root, pkgman.MANIFEST)
	if fs.write_text(path, text) != .None { return fail(fmt.aprintf("cannot write `%s`", path)) }
	status(verb, name)
	code := resolve_and_lock(root, false, "")
	if code != 0 { fs.write_text(path, old.text) }
	return code
}

// Resolves every dependency of every package in the tree, imported or not, and rewrites odin.lock.
resolve_and_lock :: proc(root: string, refresh: bool, only: string) -> int {
	sink := make_sink()
	packages, opened := open_packages(inout sink, root, root)
	if !opened { return finish(sink) }
	packages.refresh, packages.only = refresh, only
	tree, _ := load_tree(inout sink, inout packages, root, Options{})
	seen := false
	for id in tree.order {
		manifest := tree.packages[id].manifest.index
		for d in tree.packages[id].manifest.dependencies {
			seen ||= d.name == only
			if !d.is_git { continue }
			mount := strings.leak(backend.mount_path(tree, id, d.name))
			done := false
			for u in packages.used { done ||= u.mount == mount }
			if !done { adapt_fetch(inout packages, inout sink, manifest, d, mount) }
		}
	}
	if only != "" && !seen { return fail(fmt.aprintf("no dependency named `%s` in the tree", only)) }
	if finish(sink) != 0 { return 1 }
	if !pkgman.save_lock(root, locked_after(packages, tree)[:]) { return fail("cannot write odin.lock") }
	return 0
}
