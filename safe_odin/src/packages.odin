package main

import "backend"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:os"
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
	origins:   [dynamic]Origin,
	verified:  map[string]bool,          // what was found in the store, as it should be
	fetched:   map[string]pkgman.Locked, // what was found for a source and what is wanted from it
	editing:   bool,
	edited:    string, // what the root's odin.toml is about to say
	registry:  string, // `--registry`, or else `$ODIN_REGISTRY`
}

// A package that was fetched, and which registry its directories ask when they name none.
Origin :: struct {
	mount, registry: string,
	published:       bool, // it is from a registry itself
}

report_problems :: proc(inout sink: backend.Sink, problems: []pkgman.Problem, text: string) {
	for p in problems {
		if p.file != "" { backend.add_source(inout sink, p.file, p.file, text) }
		d := backend.error(inout sink, "E0002", {p.file, p.start, p.end}, String(p.message))
		if p.help != "" { backend.help(d, inout sink, String(p.help)) }
	}
}

open_packages :: proc(inout sink: backend.Sink, root, display, registry: string) -> (packages: Packages, ok: bool) {
	lock, problems := pkgman.load_lock(root, strings.leak(fmt.aprintf("%s/%s", display, pkgman.LOCKFILE)))
	if len(problems) > 0 {
		text, _ := fs.read_text(fmt.aprintf("%s/%s", root, pkgman.LOCKFILE))
		report_problems(inout sink, problems[:], strings.leak(sink text))
	}
	chosen, err := registry_choice(registry)
	if err != "" { fail(err) }
	return Packages{root = strings.leak(String(root)), lock = lock, registry = chosen}, len(problems) == 0 && err == ""
}

// The registry that was named for this one command, "" if none was.
registry_choice :: proc(option: string) -> (url: string, err: String) {
	if option != "" { return pkgman.registry_url(strings.leak(String(option))) }
	given, _ := os.get_env(pkgman.REGISTRY_VARIABLE)
	if given == "" { return "", "" }
	return pkgman.registry_url(strings.leak(sink given))
}

// The innermost package around `mount` that was fetched. It has no `mount` if there is none.
origin_around :: proc(p: Packages, mount: string) -> Origin {
	around: Origin
	for o in p.origins {
		if len(o.mount) > len(around.mount) && strings.has_prefix(mount, o.mount) && len(mount) > len(o.mount) && mount[len(o.mount)] == '.' { around = o }
	}
	return around
}

// The registry of a dependency that names none: that of its manifest, else that of the project it is in. For a package that was
// fetched, this is what its own manifest says, or else where it came from: what it asks for is never looked up in the user's registry.
registry_for :: proc(p: Packages, manifest: int, mount: string) -> string {
	if p.manifests[manifest].registry != "" { return p.manifests[manifest].registry }
	around := origin_around(p, mount)
	if around.mount != "" { return around.registry }
	return p.manifests[0].registry if p.manifests[0].registry != "" else p.registry
}

adapt_manifest :: proc(inout p: Packages, inout sink: backend.Sink, dir, display: string) -> (manifest: backend.Manifest, ok: bool) {
	m, problems := pkgman.load_manifest(dir, display)
	if p.editing && len(p.manifests) == 0 { m, problems = pkgman.read_manifest(p.edited, strings.leak(String(display))) }
	if m.found { backend.add_source(inout sink, m.display, m.display, m.text) }
	report_problems(inout sink, problems[:], m.text)
	out := backend.Manifest{found = m.found, name = m.name, index = len(p.manifests)}
	for d, i in m.dependencies {
		append(inout out.dependencies, backend.Dependency{
			name = d.name, path = d.path, is_fetched = d.path == "", index = i,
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
	want := pkgman.wanted(p.manifests[manifest].dependencies[dep.index], registry_for(p, manifest, mount))
	if pkgman.source_of(want) == "" {
		fail(inout sink, dep, fmt.aprintf("no registry is known; add `[registry]` with a `url` to %s", dep.name_span.file))
		return "", false
	}
	if want.git != "" && origin_around(p, mount).published {
		fail(inout sink, dep, "a package from a registry cannot depend on git")
		return "", false
	}
	entry: pkgman.Locked
	pinned := false
	refresh := p.refresh && (p.only == "" || p.only == dep.name)
	if !refresh {
		for e in p.lock {
			if e.mount == mount && pkgman.answers(e, want) { entry, pinned = e, true }
		}
	}
	if !pinned {
		asked := strings.leak(fmt.aprintf("%s\n%s\n%s\n%v", pkgman.source_of(want), want.name, want.rev, refresh))
		if asked not_in p.fetched {
			status("Fetching", fmt.aprintf("%s (%s)", dep.name, pkgman.source_of(want)))
			got, err := pkgman.fetch(want, refresh)
			if err != "" {
				fail(inout sink, dep, sink err)
				return "", false
			}
			p.fetched[asked] = got
		}
		entry = p.fetched[asked]
		entry.mount = strings.leak(String(mount))
	}
	store := strings.leak(pkgman.store_of(entry))
	key := strings.leak(fmt.aprintf("%s %s %s %s %s", entry.sha256, entry.checksum, entry.name, entry.version, entry.commit))
	if !p.verified[key] {
		_, err := pkgman.materialize(entry)
		if err != "" {
			fail(inout sink, dep, sink err)
			return "", false
		}
		p.verified[key] = true
	}
	own, _ := pkgman.load_manifest(store, pkgman.MANIFEST)
	append(inout p.origins, Origin{entry.mount, own.registry if own.registry != "" else entry.registry, entry.registry != ""})
	append(inout p.used, entry)
	return store, true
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
			want := pkgman.wanted(p.manifests[manifest].dependencies[d.index], registry_for(p, manifest, mount))
			if d.is_fetched && !has(p.used[:], mount) {
				declared := false
				for e in p.lock {
					if e.mount != mount || !pkgman.answers(e, want) { continue }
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

run_add :: proc(root, spec, name, registry: string) -> int {
	dep, err := pkgman.parse_spec(spec)
	if name != "" && (err == "" || dep.name != name) {
		if !pkgman.is_valid_name(name) { return fail(fmt.aprintf("`%s` is not a valid dependency name", name)) }
		dep.name = name
		if dep.git != "" || dep.path != "" { err = String{} }
	}
	if err != "" { return fail(err) }
	m, ok := open_manifest(root)
	if !ok { return 1 }
	if dep.git == "" && dep.path == "" {
		url, failed := registry_or_fail(m, registry)
		if failed { return 1 }
		if dep.req == "" {
			version, unknown := pkgman.newest_version(url, dep.package_name)
			if unknown != "" { return fail(unknown) }
			dep.req = version
		}
		// The manifest has to say it: another time, or for somebody else, the option and the variable are not there.
		if url != m.registry { dep.registry = url }
	} else if registry != "" { return fail("`--registry` is only for packages that are given by their name") }
	return replace_manifest(root, m, pkgman.with_dependency(m, dep), "Adding", dep.name)
}

// The registry that a command works with.
registry_or_fail :: proc(m: pkgman.Manifest, option: string) -> (url: string, failed: bool) {
	chosen, err := registry_choice(option)
	if err != "" {
		fail(err)
		return "", true
	}
	if chosen == "" { chosen = m.registry }
	if chosen == "" { fail(fmt.aprintf("no registry is known; use `--registry <url>`, $%s, or `[registry]` with a `url` in %s", pkgman.REGISTRY_VARIABLE, pkgman.MANIFEST)) }
	return chosen, chosen == ""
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

// Resolves the tree that the new text describes, and only then writes both files, each in one step.
@(private)
replace_manifest :: proc(root: string, old: pkgman.Manifest, text, verb, name: string) -> int {
	status(verb, name)
	return resolve_and_lock(root, false, "", true, text, old.text)
}

// Resolves every dependency of every package in the tree, imported or not, and rewrites odin.lock.
resolve_and_lock :: proc(root: string, refresh: bool, only: string, editing := false, edited := "", old := "") -> int {
	sink := make_sink()
	packages, opened := open_packages(inout sink, root, root, "")
	if !opened { return finish(sink) }
	packages.refresh, packages.only = refresh, only
	packages.editing, packages.edited = editing, strings.leak(String(edited))
	tree, _ := load_tree(inout sink, inout packages, root, Options{})
	seen := false
	for id in tree.order {
		manifest := tree.packages[id].manifest.index
		for d in tree.packages[id].manifest.dependencies {
			seen ||= d.name == only
			if !d.is_fetched { continue }
			mount := strings.leak(backend.mount_path(tree, id, d.name))
			done := false
			for u in packages.used { done ||= u.mount == mount }
			if !done { adapt_fetch(inout packages, inout sink, manifest, d, mount) }
		}
	}
	if only != "" && !seen { return fail(fmt.aprintf("no dependency named `%s` in the tree", only)) }
	if finish(sink) != 0 { return 1 }
	path := fmt.aprintf("%s/%s", root, pkgman.MANIFEST)
	staged := fmt.aprintf("%s.tmp%d", path, os.get_pid())
	if editing && fs.replace_text(path, staged, edited) != .None {
		fs.remove(staged)
		return fail(fmt.aprintf("cannot write `%s`", path))
	}
	if !pkgman.save_lock(root, locked_after(packages, tree)[:]) {
		if editing { fs.replace_text(path, staged, old) }
		return fail("cannot write odin.lock")
	}
	return 0
}
