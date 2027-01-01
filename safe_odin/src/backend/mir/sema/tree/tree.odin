// The strict downward-only package tree.
//
// A package may depend on its own subpackages, on dependencies its own manifest mounts under it,
// and on the implicit bottom layer. Every other edge is a hard error[E0101], reported before any
// type checking happens. Packages are returned bottom-up: children always precede their parent.
package tree

import "frontend"
import "std:fmt"
import "std:fs"
import "std:hash"
import "std:strings"

// The implicit bottom layer, importable from every package.
@(private)
is_bottom_layer :: proc(collection: string) -> bool { return collection == "base" || collection == "std" || collection == "core" }

// What the resolver needs to know about a manifest. The package manager lives in another branch of
// the compiler's own tree, so the root converts between the two.
Dependency :: struct {
	name:       string,
	path:       string, // set for `{ path = "..." }`
	name_span:  Span,
	path_span:  Span,
	is_fetched: bool,
	index:      int, // position in the package manager's list
}

Manifest :: struct {
	found:        bool,
	name:         string,
	dependencies: [dynamic]Dependency,
	index:        int, // what the package manager knows it by
}

// The directory with the sources of `std:<name>`. It is not `known` if there are none.
Library_Source :: struct {
	dir:   string,
	known: bool,
	err:   string,
}

// What the resolver asks of the package manager, which it cannot see. `Host` is the state of that.
// All text that these give or are given lasts until the program ends, so `Host` must not own any.
Hooks :: struct($Host: typeid) {
	load_manifest: proc(inout host: Host, inout sink: Sink, dir, display: string) -> (Manifest, bool),
	// The immutable cache directory of a git dependency mounted at `mount`.
	fetch:   proc(inout host: Host, inout sink: Sink, manifest: int, dep: Dependency, mount: string) -> (dir: string, ok: bool),
	library: proc(inout host: Host, name: string) -> Library_Source,
}

Package_Id :: distinct u32 // of `Tree.packages`; zero is none
File_Id    :: distinct u32 // of `Tree.files`; zero is none

Import :: struct {
	name:   string,     // name bound in the importing file
	pkg:    Package_Id, // zero if all of it is built into the compiler
	bottom: string,     // e.g. "std:fmt", for the bottom layer
	span:   Span,
}

Child :: struct {
	name:     string,
	pkg:      Package_Id,
	imported: bool, // false for subpackages that only `check` and `test` look at
	at:       Span, // the first import
}

Package :: struct {
	dir:         string, // canonical directory holding the .odin files
	home:        string, // canonical directory holding odin.toml; differs from `dir` with a src/ layout
	display:     string,
	rel:         string,          // path relative to the root package, used in panic locations
	path:        [dynamic]string, // canonical tree path, e.g. {"app", "a", "json"}
	parent:      Package_Id,
	children:    [dynamic]Child,
	files:       [dynamic]File_Id,
	manifest:    Manifest,
	libraries:   [dynamic]string, // system libraries named by `foreign import`
	c_sources:   [dynamic]string, // vendored C named by `foreign import`
	c_scan:      C_Scan,          // of these, and of what they include from the package
	source_hash: string,
	reachable:   bool, // reachable from the root through imports
	library:     bool, // part of `std:`; the root of a tree of its own
}

// Entry 0 of `packages` and `files` stands for "none". Text in here lives until the program ends.
Tree :: struct {
	packages: [dynamic]Package,
	files:    [dynamic]File,
	imports:  [dynamic][dynamic]Import, // by File_Id
	root:     Package_Id,
	order:    [dynamic]Package_Id,   // bottom-up
	library:  map[string]Package_Id, // the `std:` packages in use, by name; zero if one failed to load
}

tree_path :: proc(t: Tree, p: Package_Id) -> String { return strings.join(t.packages[p].path[:], ".") }

// Where the dependency `name` of `p` is mounted, seen from the root package. The root's own name is
// left out: it may be that of the directory the project happens to be checked out into.
mount_path :: proc(t: Tree, p: Package_Id, name: string) -> String {
	if t.packages[p].parent == 0 { return strings.copy_of(name) }
	return strings.concatenate({strings.join(t.packages[p].path[1:], "."), ".", name})
}

@(private)
Loader :: struct($Host: typeid) {
	hooks:       Hooks(Host),
	collections: map[string]string, // `-collection:name=dir`, honoured for the root package only
	stack:       [dynamic]string,   // canonical directories being loaded
	bottom:      int,               // where those of the current tree start; a library is a tree of its own
	loaded:      map[string]bool,   // canonical directories loaded anywhere
}

// Loads the package in `dir` and everything below it. `display` is how `dir` is spelled in diagnostics.
// The text of all arguments has to last until the program ends.
load :: proc(inout sink: Sink, inout host: $H, hooks: Hooks(H), collections: map[string]string, dir, display: string) -> (tree: Tree, ok: bool) {
	t: Tree
	append(inout t.packages, Package{})
	append(inout t.files, File{})
	append(inout t.imports, [dynamic]Import{})
	found, exists := canonical(dir)
	if !exists || !fs.is_dir(found) {
		error(inout sink, "E0432", Span{}, fmt.aprintf("package directory `%s` does not exist", dir))
		return t, false
	}
	l := Loader(H){hooks = hooks, collections = clone(collections)}
	t.root = load_package(inout sink, inout host, inout l, inout t, 0, "", strings.leak(sink found), display, "", Span{})
	if t.root == 0 { return t, false }
	mark_reachable(inout t, t.root)
	return t, error_count(sink) == 0
}

@(private="file")
mark_reachable :: proc(inout t: Tree, p: Package_Id) {
	t.packages[p].reachable = true
	for i in 0..<len(t.packages[p].children) {
		c := t.packages[p].children[i]
		if c.imported { mark_reachable(inout t, c.pkg) }
	}
}

@(private="file")
has_odin_files :: proc(dir: string) -> bool {
	entries, err := fs.read_directory(dir)
	if err != .None { return false }
	for e in entries { if is_source_name(e.name) && e.kind != .Directory { return true } }
	return false
}

// Editors keep locks and backups in dot files.
@(private="file")
is_source_name :: proc(name: string) -> bool { return strings.has_suffix(name, ".odin") && !strings.has_prefix(name, ".") }

// Whether `dir` is the home of a package, in either layout.
@(private="file")
is_package_home :: proc(dir: string) -> bool { return has_odin_files(dir) || has_odin_files(join(dir, "src")) }

@(private="file")
host_suffix_matches :: proc(name: string) -> bool {
	os, arch := "", ""
	when ODIN_OS == .Windows { os = "windows" } else when ODIN_OS == .Darwin { os = "darwin" } else when ODIN_OS == .Linux { os = "linux" }
	when ODIN_ARCH == .amd64 { arch = "amd64" } else when ODIN_ARCH == .arm64 { arch = "arm64" }
	oses := [?]string{"windows", "darwin", "linux", "essence", "freebsd", "openbsd", "netbsd", "haiku", "wasi", "js", "orca", "freestanding"}
	arches := [?]string{"amd64", "i386", "arm32", "arm64", "wasm32", "wasm64p32", "riscv64"}
	parts := strings.split(strings.trim_suffix(name, ".odin"), "_")
	if len(parts) < 2 { return true }
	last := parts[len(parts)-1]
	before := parts[len(parts)-2] if len(parts) > 2 else ""
	if is_one_of(last, oses[:]) { return strings.equal_fold(last, os) && (strings.equal_fold(before, arch) || !is_one_of(before, arches[:])) }
	if is_one_of(last, arches[:]) { return strings.equal_fold(last, arch) && (strings.equal_fold(before, os) || !is_one_of(before, oses[:])) }
	return true
}

@(private="file")
is_one_of :: proc(text: string, names: []string) -> bool {
	for n in names { if strings.equal_fold(n, text) { return true } }
	return false
}

// Whether the entry at `path` really is inside `dir`, and not a link to somewhere else.
@(private="file")
stays_in :: proc(path, dir: string) -> bool {
	canon, exists := canonical(path)
	return exists && parent_dir(canon) == dir
}

@(private="file")
file_escapes :: proc(inout sink: Sink, display: string) {
	violation(inout sink, Span{display, 0, 0}, fmt.aprintf("canonical path of `%s` escapes the package's subtree", display),
		"", "copy the file into the package, or turn it into a subpackage or a manifest dependency")
}

// Zero if there is no such package; why was reported. All the text here and in what follows goes into
// tables that last until the program ends, so it does too: a path is leaked when it is made.
@(private="file")
MAX_DEPTH :: 256 // each takes some of the compiler's own stack

@(private="file")
MAX_PACKAGES :: 2000

@(private="file")
load_package :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, parent: Package_Id, name, home, display, rel: string, at: Span) -> Package_Id {
	if len(l.stack) > MAX_DEPTH {
		error(inout sink, "E0658", at, fmt.aprintf("more than %d packages inside of each other: not supported by Safe Odin", MAX_DEPTH), "one too many")
		return 0
	}
	if len(t.packages) > MAX_PACKAGES {
		// Everything that is mounted counts: a chain of packages that mount each other twice doubles with each one.
		error(inout sink, "E0658", at, fmt.aprintf("more than %d packages in one tree: not supported by Safe Odin", MAX_PACKAGES), "one too many")
		return 0
	}
	p := Package_Id(len(t.packages))
	append(inout t.packages, Package{parent = parent, home = home, dir = home, display = display, rel = rel, library = parent == 0 && strings.has_prefix(rel, "std:")})

	manifest_path := join(home, "odin.toml")
	manifest_display := strings.leak(join(display, "odin.toml"))
	if fs.link_kind(manifest_path) != .None && !stays_in(manifest_path, home) {
		file_escapes(inout sink, manifest_display)
		return 0
	}
	manifest, manifest_ok := l.hooks.load_manifest(inout host, inout sink, home, manifest_display)
	t.packages[p].manifest = manifest
	if !manifest_ok { return 0 }

	// A `src/` layout keeps the manifest one level above the sources.
	if !has_odin_files(home) {
		src := join(home, "src")
		canon, exists := canonical(src)
		if exists && canon != src {
			violation(inout sink, at, fmt.aprintf("canonical path escapes `%s`: `%s/src`", display, display), fmt.aprintf("symlink resolves to `%s`", canon),
				"keep the sources inside the package's own directory")
			return 0
		}
		if !exists || !has_odin_files(src) {
			error(inout sink, "E0432", at, fmt.aprintf("package `%s` contains no `.odin` files", display), "imported here")
			return 0
		}
		t.packages[p].dir = strings.leak(sink src)
		t.packages[p].display = strings.leak(join(display, "src"))
		t.packages[p].rel = strings.leak(join(rel, "src")) if rel != "" else "src"
	}

	if parent != 0 {
		for i in 0..<len(t.packages[parent].path) {
			part := t.packages[parent].path[i]
			append(inout t.packages[p].path, part)
		}
		append(inout t.packages[p].path, name)
	} else {
		own := t.packages[p].manifest.name
		if t.packages[p].library { own = rel } else if own == "" { own = base_name(home) }
		append(inout t.packages[p].path, own)
	}

	dir := t.packages[p].dir
	for i in l.bottom..<len(l.stack) {
		if l.stack[i] == dir {
			violation(inout sink, at, "self-import forbidden: the package would contain itself", "this resolves back to the importing package",
				"remove the import; declarations of the same package are already in scope")
			return 0
		}
	}
	append(inout l.stack, dir)
	l.loaded[dir] = true
	l.loaded[home] = true

	parse_ok := load_files(inout sink, inout t, p)
	if !check_manifest(inout sink, t, p) { parse_ok = false }
	for i in 0..<len(t.packages[p].files) { resolve_imports(inout sink, inout host, inout l, inout t, p, t.packages[p].files[i]) }
	if parse_ok { discover_unimported(inout sink, inout host, inout l, inout t, p) }
	append(inout t.order, p)
	pop(inout l.stack)
	return p
}

@(private="file")
load_files :: proc(inout sink: Sink, inout t: Tree, p: Package_Id) -> bool {
	dir, shown := t.packages[p].dir, t.packages[p].display
	entries, err := fs.read_directory(dir)
	if err != .None {
		error(inout sink, "E0432", Span{}, fmt.aprintf("cannot read directory `%s`", shown))
		return false
	}
	ok := true
	digest: [dynamic]string // what identifies the package, put together at the end
	for e in entries {
		is_odin := is_source_name(e.name)
		is_c := strings.has_suffix(e.name, ".c") || strings.has_suffix(e.name, ".h")
		if !is_odin && !is_c || e.kind == .Directory { continue }
		if is_odin && !host_suffix_matches(e.name) { continue }
		path := strings.leak(join(dir, e.name))
		display := strings.leak(join(shown, e.name))
		if !stays_in(path, dir) {
			file_escapes(inout sink, display)
			ok = false
			continue
		}
		content, unreadable := fs.read_text(path)
		if unreadable != .None {
			error(inout sink, "E0432", Span{}, fmt.aprintf("cannot read `%s`", display))
			ok = false
			continue
		}
		text := strings.leak(sink content)
		feed(inout digest, fmt.aprintf("%s %d\n", e.name, len(text)), text)
		if !is_odin {
			visited: map[string]bool
			if !follow_includes(inout sink, inout digest, inout visited, t, p, path, display, text) { ok = false }
			continue
		}

		file, parsed := frontend.parse_file(inout sink, path, path[len(path)-len(e.name):], display, text)
		if !parsed {
			ok = false
			// Keep the imports that did parse: tree violations are worth reporting either way.
		} else if !file.for_host {
			continue
		}
		if !load_texts(inout sink, inout digest, t, p, inout file) { ok = false }
		append(inout t.packages[p].files, File_Id(len(t.files)))
		append(inout t.files, sink file)
		append(inout t.imports, [dynamic]Import{})
	}
	sum := hash.sha256_start()
	for part in digest { hash.sha256_text(inout sum, part) }
	t.packages[p].source_hash = strings.leak(hash.sha256_hex(sum))
	return ok
}

@(private="file")
feed :: proc(inout digest: [dynamic]string, sink head: String, text: string) {
	append(inout digest, strings.leak(sink head))
	append(inout digest, text)
	append(inout digest, "\n")
}

// Reads the files named by `#load`. They belong to the package like its sources, so they have to lie
// inside it, where its subpackages are too, and are part of what identifies it.
@(private="file")
load_texts :: proc(inout sink: Sink, inout digest: [dynamic]string, t: Tree, p: Package_Id, inout file: File) -> bool {
	ok := true
	for i in 0..<len(file.syntax.nodes) {
		x, is_load := file.syntax.nodes[i].data.(Load_Expr)
		if !is_load { continue }
		span := node_span(file, Node_Id(i))
		literal, _ := data(file, x.path).(Basic_Lit)
		path := literal.text[1:len(literal.text)-1]
		canon, exists := canonical(join(t.packages[p].dir, path))
		if is_absolute(path) || exists && !is_inside(canon, t.packages[p].home) {
			violation(inout sink, span, fmt.aprintf("`#load` escapes package `%s`: `%s`", tree_path(t, p), path), "must lie inside the package's directory",
				"keep the file inside the package that loads it")
			ok = false
			continue
		}
		content, unreadable := fs.read_text(canon)
		if !exists || unreadable != .None {
			error(inout sink, "E0432", span, fmt.aprintf("cannot read `%s`", path), "not found" if !exists else "not a readable file")
			ok = false
			continue
		}
		text := strings.leak(sink content)
		file.syntax.nodes[i].data = Load_Expr{x.path, text}
		feed(inout digest, fmt.aprintf("#load %s %d\n", path, len(text)), text)
	}
	return ok
}

@(private="file")
LEAVES :: "leaves the package's directory"

// Where the C compiler finds an included file: `path` as it is spelled, `canon` as it really is.
// Both are empty for a file it would have to look for outside the package. `why` says what is wrong
// with the include, if anything.
@(private="file")
Included :: struct { path, canon, why: String }

@(private="file")
include_path :: proc(p: Package, from: string, name: C_Token) -> Included {
	if is_absolute(name.text) { return Included{why = LEAVES} }
	spelled, _ := strings.replace_all(name.text, "\\", "/")
	parts := strings.split(spelled, "/")
	if name.kind == .System_Header {
		for part in parts { if part == ".." { return Included{why = LEAVES} } }
		return Included{}
	}
	dir := parent_dir(from)
	at := strings.copy_of(dir)
	path := String{}
	for part, i in parts {
		if part == "" || part == "." { continue }
		next, exists := strings.copy_of(parent_dir(at)), true
		if part != ".." { next, exists = canonical(join(at, part)) }
		if !exists {
			// A system header after all, or the C compiler's error to report, unless it points outside.
			outside := join(dir, spelled)
			if outside != p.home && !is_inside(outside, p.home) { return Included{why = LEAVES} }
			return Included{}
		}
		if next != p.home && !is_inside(next, p.home) {
			if part == ".." { return Included{why = LEAVES} }
			return Included{why = fmt.aprintf("resolves to `%s`", next)}
		}
		if i == len(parts)-1 { path = join(at, part) }
		at = next
	}
	if path == "" { path = clone(at) }
	for up := parent_dir(at); up != p.home && is_inside(up, p.home); up = parent_dir(up) {
		if up != p.dir && is_package_home(up) { return Included{why = "belongs to a subpackage"} }
	}
	return Included{path = path, canon = at}
}

// C sources belong to their package as much as Odin sources do: what they include by name has to
// lie inside it, outside of its subpackages, and is part of what identifies the package.
@(private="file")
follow_includes :: proc(inout sink: Sink, inout digest: [dynamic]string, inout visited: map[string]bool, t: Tree, p: Package_Id, path, display, text: string) -> bool {
	if path in visited { return true }
	visited[path] = true
	ok := true
	home, dir := t.packages[p].home, t.packages[p].dir
	tokens := c_tokens(text)
	if at, found := c_assembler_include(tokens[:]); found {
		add_source(inout sink, display, display, text)
		violation(inout sink, Span{display, at.start, at.end}, fmt.aprintf("inline assembly in package `%s` reads a file", tree_path(t, p)), "cannot be checked to lie inside the package",
			"use `#embed`, which can")
		ok = false
	}
	for inc in c_includes(tokens[:]) {
		span := Span{display, inc.name.start, inc.name.end}
		if inc.opaque {
			add_source(inout sink, display, display, text)
			help(error(inout sink, "E0658", span, "the file name is computed by a macro", "cannot be checked to lie inside the package"), inout sink, "write the file name out")
			ok = false
			continue
		}
		found := include_path(t.packages[p], path, inc.name)
		if found.why != "" {
			add_source(inout sink, display, display, text)
			violation(inout sink, span, fmt.aprintf("C include escapes package `%s`: `%s`", tree_path(t, p), inc.name.text), clone(found.why),
				"vendor the file inside the package that includes it")
			ok = false
			continue
		}
		if found.canon == "" { continue }
		content, unreadable := fs.read_text(found.canon)
		if unreadable != .None { continue }
		inner := strings.leak(sink content)
		feed(inout digest, fmt.aprintf("%s %d\n", found.canon[len(home)+1:], len(inner)), inner)
		if inc.embeds || inc.tests { continue }
		below := strings.copy_of(found.canon[len(dir)+1:]) if is_inside(found.canon, dir) else fmt.aprintf("../%s", found.canon[len(home)+1:])
		shown := strings.leak(join(t.packages[p].display, below))
		if !follow_includes(inout sink, inout digest, inout visited, t, p, strings.leak(clone(found.path)), shown, inner) { ok = false }
	}
	return ok
}

// Reads what a C source and everything it includes from the package declare. Problems were reported
// when the package's files were loaded.
@(private="file")
collect_c :: proc(inout p: Package, inout visited: map[string]bool, path: string, source: int) {
	if path in visited { return }
	visited[path] = true
	content, unreadable := fs.read_text(path)
	if unreadable != .None { return }
	tokens := c_tokens(strings.leak(sink content))
	scan_c(inout p.c_scan, tokens[:], source)
	for inc in c_includes(tokens[:]) {
		if inc.embeds || inc.tests || inc.opaque { continue }
		found := include_path(p, path, inc.name)
		if found.why == "" && found.canon != "" { collect_c(inout p, inout visited, strings.leak(clone(found.path)), source) }
	}
}

@(private="file")
violation :: proc(inout sink: Sink, span: Span, sink message: String, sink label_text: String, sink help_text: String) -> Diag_Id {
	return help(error(inout sink, "E0101", span, sink message, sink label_text), inout sink, sink help_text)
}

// Every `path` dependency must stay inside the declaring package, whether or not it is imported.
@(private="file")
check_manifest :: proc(inout sink: Sink, t: Tree, p: Package_Id) -> bool {
	ok := true
	for dep in t.packages[p].manifest.dependencies {
		if dep.is_fetched { continue }
		if _, dep_ok := path_dependency(inout sink, t, p, dep); !dep_ok { ok = false }
	}
	return ok
}

@(private="file")
path_dependency :: proc(inout sink: Sink, t: Tree, p: Package_Id, dep: Dependency) -> (dir: String, ok: bool) {
	HELP :: "move the dependency below this package's directory, or let the common ancestor own it and pass it down"
	raw := dep.path
	own, home := t.packages[p].dir, t.packages[p].home
	escapes := is_absolute(raw)
	for part in strings.split(normalize(raw), "/") { if part == ".." { escapes = true } }
	if escapes {
		violation(inout sink, dep.path_span, fmt.aprintf("manifest path escapes package root: `%s`", raw),
			fmt.aprintf("`%s` may only mount directories inside itself", tree_path(t, p)), HELP)
		return "", false
	}
	canon, exists := canonical(join(home, raw))
	if !exists {
		error(inout sink, "E0432", dep.path_span, fmt.aprintf("dependency directory `%s` does not exist", raw), "declared here")
		return "", false
	}
	if !is_inside(canon, home) {
		violation(inout sink, dep.path_span, fmt.aprintf("manifest path escapes package root: `%s` leads to `%s`", raw, canon),
			"a symlink takes this path outside the package", HELP)
		return "", false
	}
	// Reaching through another package's directory would bypass its encapsulation.
	for up := parent_dir(canon); is_inside(up, home) && up != own; up = parent_dir(up) {
		if is_package_home(up) || fs.exists(join(up, "odin.toml")) {
			violation(inout sink, dep.path_span, fmt.aprintf("manifest path `%s` reaches a private subpackage of `%s`", raw, base_name(up)),
				"bypasses the package that owns it", fmt.aprintf("depend on `%s` and let it re-export what you need", base_name(up)))
			return "", false
		}
	}
	return canon, true
}

@(private="file")
resolve_imports :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id, f: File_Id) {
	list: [dynamic]Import
	names: map[string]Span
	imports, decls := t.files[f].syntax.imports, t.files[f].syntax.decls
	path := t.files[f].path
	for i in 0..<int(imports.count) {
		n := t.files[f].syntax.links[int(imports.first)+i]
		decl, _ := data(t.files[f], n).(Import_Decl)
		raw := decl.path
		span := Span{path, decl.path_start, decl.path_start+max(1, len(raw))}
		if len(raw) < 2 { continue }
		imp, ok := resolve_import(inout sink, inout host, inout l, inout t, p, raw[1:len(raw)-1], span)
		if !ok { continue }
		imp.span = span
		if decl.name != "" { imp.name = decl.name }
		if imp.bottom != "" && !strings.has_prefix(imp.bottom, "base:") {
			library, library_ok := load_library(inout sink, inout host, inout l, inout t, p, f, imp.bottom[strings.index_byte(imp.bottom, ':')+1:], imp.name, span)
			if !library_ok { continue }
			imp.pkg = library
		}
		if previous, dup := names[imp.name]; dup && imp.name != "_" {
			label(error(inout sink, "E0428", span, fmt.aprintf("the name `%s` is imported twice in this file", imp.name), "imported again here"), inout sink,
				previous, "first imported here")
			continue
		}
		names[imp.name] = span
		append(inout list, imp)
	}
	for i in 0..<int(decls.count) {
		decl := t.files[f].syntax.links[int(decls.first)+i]
		if fi, is_foreign := data(t.files[f], decl).(Foreign_Import_Decl); is_foreign { resolve_foreign(inout sink, inout t, p, f, fi) }
		reject_conditional_foreign(inout sink, t.files[f], decl, false)
	}
	t.imports[f] = list
}

// The tree is settled before any constant is evaluated, so what to link cannot depend on one.
@(private="file")
reject_conditional_foreign :: proc(inout sink: Sink, file: File, s: Node_Id, inside: bool) {
	#partial switch x in data(file, s) {
	case When_Stmt:
		reject_conditional_foreign(inout sink, file, x.body, true)
		reject_conditional_foreign(inout sink, file, x.else_stmt, true)
	case Block_Stmt: if inside { for y in frontend.nodes(file, x.stmts) { reject_conditional_foreign(inout sink, file, y, true) } }
	case Foreign_Import_Decl:
		if inside {
			help(error(inout sink, "E0658", node_span(file, s), "`foreign import` inside `when`: not supported by Safe Odin yet", "unsupported"), inout sink,
				"move it into a file of its own with a suffix such as `_linux.odin` or `_windows.odin`")
		}
	}
}

@(private="file")
resolve_import :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id, text: string, span: Span) -> (imp: Import, ok: bool) {
	self := tree_path(t, p)
	colon := strings.index_byte(text, ':')
	if colon >= 0 && text[:colon] in l.collections {
		return resolve_collection(inout sink, inout host, inout l, inout t, p, text[:colon], text[colon+1:], text, span)
	}
	if is_absolute(text) {
		violation(inout sink, span, fmt.aprintf("absolute import path forbidden: `%s`", text), "leaves the package tree",
			fmt.aprintf("place the package under `%s/`, or declare it in `%s/odin.toml`", self, self))
		return Import{}, false
	}
	if colon >= 0 { return resolve_collection(inout sink, inout host, inout l, inout t, p, text[:colon], text[colon+1:], text, span) }

	normal := strings.leak(normalize_import(text))
	parts := strings.split(normal, "/")
	for part in parts {
		if part == ".." {
			report_upward(inout sink, t, p, text, parts[:], span)
			return Import{}, false
		}
	}
	if len(parts) == 1 && (parts[0] == "." || parts[0] == "") {
		violation(inout sink, span, fmt.aprintf("self-import forbidden: `%s`", text), fmt.aprintf("this is `%s` itself", self),
			"remove the import; declarations of the same package are already in scope")
		return Import{}, false
	}
	if len(parts) > 1 {
		violation(inout sink, span, fmt.aprintf("nested subpackage bypasses `%s`: `%s`", parts[0], text),
			fmt.aprintf("`%s` may only import its direct subpackages", self),
			fmt.aprintf("import \"%s\" and have it re-export what you need, e.g. `name :: %s.name`", parts[0], parts[len(parts)-1]))
		return Import{}, false
	}

	name := parts[0]
	own, home, shown, rel := t.packages[p].dir, t.packages[p].home, t.packages[p].display, t.packages[p].rel
	is_local := has_subdirectory(own, name)
	for i in 0..<len(t.packages[p].manifest.dependencies) {
		dep := t.packages[p].manifest.dependencies[i]
		if dep.name != name { continue }
		dir := String{}
		if dep.is_fetched {
			stored, fetched := l.hooks.fetch(inout host, inout sink, t.packages[p].manifest.index, dep, strings.leak(mount_path(t, p, name)))
			if !fetched { return Import{}, false }
			found, exists := canonical(stored)
			if !exists { return Import{}, false }
			dir = found
		} else {
			found, valid := path_dependency(inout sink, t, p, dep)
			if !valid { return Import{}, false }
			dir = found
		}
		if is_local && dir != join(own, name) {
			label(error(inout sink, "E0428", span, fmt.aprintf("`%s` is both a subpackage and a manifest dependency", name), "ambiguous import"), inout sink,
				dep.name_span, "dependency declared here")
			return Import{}, false
		}
		if dep.is_fetched {
			stored := strings.leak(sink dir)
			return mount(inout sink, inout host, inout l, inout t, p, name, stored, stored, below(rel, name), span)
		}
		display := strings.leak(join(shown if own == home else parent_dir_rel(shown), dep.path))
		place := strings.leak(join((rel if rel != "" else ".") if own == home else parent_dir_rel(rel), dep.path))
		return mount(inout sink, inout host, inout l, inout t, p, name, strings.leak(sink dir), display, place, span)
	}
	if !is_local {
		d := error(inout sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), fmt.aprintf("no subpackage `%s` in `%s`", name, self))
		help(d, inout sink, fmt.aprintf("create `%s/`, or add `%s` with `odin add`", join(shown, name), name))
		return Import{}, false
	}
	canon, exists := canonical(join(own, name))
	if !exists {
		error(inout sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), "broken symlink")
		return Import{}, false
	}
	if canon == own {
		violation(inout sink, span, fmt.aprintf("self-import forbidden: `%s` is a symlink to the importing package", text), "leads back to this package",
			"remove the import; declarations of the same package are already in scope")
		return Import{}, false
	}
	if parent_dir(canon) != own {
		violation(inout sink, span, fmt.aprintf("canonical path escapes `%s` subtree: `%s`", strings.join(t.packages[p].path[:], "/"), text),
			fmt.aprintf("symlink resolves to `%s`", canon),
			"symlinks may not reach outside the importing package's own subpackages; mount shared code through the common parent")
		return Import{}, false
	}
	return mount(inout sink, inout host, inout l, inout t, p, name, strings.leak(sink canon), strings.leak(join(shown, name)), below(rel, name), span)
}

// The path from the root package to `name` in the package at `rel`.
@(private="file")
below :: proc(rel, name: string) -> string { return strings.leak(join(rel, name)) if rel != "" else name }

@(private="file")
parent_dir_rel :: proc(s: string) -> string {
	i := strings.last_index_byte(s, '/')
	return s[:i] if i >= 0 else "."
}

// Keeps `..` visible: cleaning `a/../b` first would hide the traversal.
@(private="file")
normalize_import :: proc(text: string) -> String {
	s, _ := strings.replace_all(text, "\\", "/")
	parts: [dynamic]string
	for part, i in strings.split(s, "/") {
		if part == "" || (part == "." && i > 0) { continue }
		append(inout parts, part)
	}
	from := 1 if len(parts) > 1 && parts[0] == "." else 0
	return strings.join(parts[from:], "/")
}

// Exact-case lookup, so a tree that resolves on Linux resolves identically on macOS and Windows.
@(private="file")
has_subdirectory :: proc(dir, name: string) -> bool {
	entries, err := fs.read_directory(dir)
	if err != .None { return false }
	for e in entries { if e.name == name && (e.kind == .Directory || e.kind == .Symlink) { return true } }
	return false
}

@(private="file")
mount :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id, name, dir, display, rel: string, span: Span) -> (imp: Import, ok: bool) {
	for i in 0..<len(t.packages[p].children) {
		c := t.packages[p].children[i]
		if c.name != name { continue }
		if t.packages[c.pkg].home != dir {
			label(error(inout sink, "E0428", span, fmt.aprintf("two different packages would be mounted as `%s.%s`", tree_path(t, p), name), fmt.aprintf("this is `%s`", display)), inout sink,
				c.at, fmt.aprintf("already taken by `%s`", t.packages[c.pkg].display))
			return Import{}, false
		}
		return Import{name = name, pkg = c.pkg}, true
	}
	child := load_package(inout sink, inout host, inout l, inout t, p, name, dir, display, rel, span)
	if child == 0 { return Import{}, false }
	append(inout t.packages[p].children, Child{name, child, true, span})
	return Import{name = name, pkg = child}, true
}

@(private="file")
resolve_collection :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id, collection, path, text: string, span: Span) -> (imp: Import, ok: bool) {
	if is_bottom_layer(collection) { return Import{name = base_name(path), bottom = text}, true }
	dir, known := l.collections[collection]
	if t.packages[p].parent != 0 {
		d := violation(inout sink, span, fmt.aprintf("undeclared collection `%s` in subpackage `%s`", collection, tree_path(t, p)),
			"only the root package may use `-collection:` mappings",
			fmt.aprintf("declare `%s` under [dependencies] in `%s`", base_name(path), join(t.packages[p].display, "odin.toml")))
		if known { note(d, inout sink, fmt.aprintf("`-collection:%s=%s` is visible to the root package only", collection, dir)) }
		return Import{}, false
	}
	if !known {
		violation(inout sink, span, fmt.aprintf("undeclared collection `%s`", collection), "not part of the package tree",
			fmt.aprintf("declare the package under [dependencies], or pass `-collection:%s=<dir>`", collection))
		return Import{}, false
	}
	for part in strings.split(normalize_import(path), "/") {
		if part == ".." || part == "." || part == "" {
			violation(inout sink, span, fmt.aprintf("collection path escapes its root: `%s`", text), "parent traversal forbidden (`..`)", "name a package inside the collection")
			return Import{}, false
		}
	}
	base, base_ok := canonical(dir)
	canon, exists := canonical(join(dir, path))
	if !base_ok || !exists {
		error(inout sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), fmt.aprintf("not found in `%s`", dir))
		return Import{}, false
	}
	if !is_inside(canon, base) {
		violation(inout sink, span, fmt.aprintf("collection path escapes its root: `%s`", text), fmt.aprintf("resolves to `%s`", canon), "name a package inside the collection")
		return Import{}, false
	}
	// Reaching through another package's directory would bypass its encapsulation.
	own, home := t.packages[p].dir, t.packages[p].home
	for up := parent_dir(canon); up == base || is_inside(up, base) || is_inside(up, home); up = parent_dir(up) {
		if up == own || up == home || !is_package_home(up) && !fs.exists(join(up, "odin.toml")) { continue }
		violation(inout sink, span, fmt.aprintf("`%s` is a private subpackage of `%s`", text, base_name(up)), "bypasses the package that owns it",
			fmt.aprintf("import `%s` and let it re-export what you need", base_name(up)))
		return Import{}, false
	}
	name := base_name(path)
	return mount(inout sink, inout host, inout l, inout t, p, name, strings.leak(sink canon), strings.leak(join(dir, path)), name, span)
}

// The bottom layer. Part of it is built into the compiler, the rest are packages like any other,
// except that they are the bottom: they cannot see one another, only what is built in. Where a
// name has both halves, the package is only loaded for a file that asks for something of it.
@(private="file")
load_library :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id, f: File_Id, name, bound: string, span: Span) -> (pkg: Package_Id, ok: bool) {
	if t.packages[p].library || !uses_package(t.files[f], name, bound) { return 0, true }
	if found, loaded := t.library[name]; loaded { return found, found != 0 }
	source := l.hooks.library(inout host, name)
	if !source.known { return 0, true }
	loaded := Package_Id(0)
	if source.err != "" {
		error(inout sink, "E0463", span, fmt.aprintf("cannot use `std:%s`: %s", name, source.err), "required here")
	} else if canon, exists := canonical(source.dir); exists {
		spelled := strings.leak(fmt.aprintf("std:%s", name))
		saved := l.bottom
		l.bottom = len(l.stack)
		loaded = load_package(inout sink, inout host, inout l, inout t, 0, "", strings.leak(clone(canon)), spelled, spelled, span)
		l.bottom = saved
	}
	t.library[name] = loaded
	return loaded, loaded != 0
}

@(private="file")
uses_package :: proc(file: File, name, bound: string) -> bool {
	if name != "fmt" && name != "os" { return true }
	for node in file.syntax.nodes {
		x, selects := node.data.(Selector_Expr)
		if selects && name_of(file, x.expr) == bound && !is_built_in(name, name_of(file, x.field)) { return true }
	}
	return false
}

// What the type checker provides under the names of packages that also have sources.
is_built_in :: proc(name, member: string) -> bool {
	if name == "os" { return member == "exit" }
	verb := member
	for prefix in ([]string{"sb", "a", "t", "e"}) {
		if strings.has_prefix(member, prefix) {
			verb = member[len(prefix):]
			break
		}
	}
	return verb == "print" || verb == "println" || verb == "printf" || verb == "printfln"
}

@(private="file")
report_upward :: proc(inout sink: Sink, t: Tree, p: Package_Id, text: string, parts: []string, span: Span) {
	self := tree_path(t, p)
	ups := 0
	for part in parts {
		if part != ".." { break }
		ups += 1
	}
	rest := parts[ups:]
	kind, label_text := "", String{}
	switch {
	case len(rest) == 0 && ups == 1:
		kind, label_text = "parent traversal forbidden (`..`)", "this names the parent package"
	case len(rest) == 0:
		kind, label_text = "ancestor traversal forbidden", "this names an ancestor package"
	case ups == 0:
		kind, label_text = "parent traversal forbidden (`..`)", "`..` is banned in import paths"
	case ups == 1 && len(rest) == 1:
		kind, label_text = "sibling reference forbidden", fmt.aprintf("`%s` cannot see its sibling `%s`", self, rest[0])
	case:
		kind, label_text = "cross-branch reference forbidden", "this package is in another branch of the tree"
	}
	common := p
	for _ in 0..<max(ups, 1) { if t.packages[common].parent != 0 { common = t.packages[common].parent } }
	remedy := fmt.aprintf("let `%s` import both packages and wire them together with parameters, procedure values or `$T`", tree_path(t, common))
	if len(rest) == 0 {
		remedy = fmt.aprintf("pass what `%s` needs from `%s` as parameters, procedure values or `$T`, or move it into a subpackage of `%s`",
			self, tree_path(t, common), self)
	}
	d := violation(inout sink, span, fmt.aprintf("%s: `%s`", kind, text), sink label_text, sink remedy)
	note(d, inout sink, fmt.aprintf("`%s` may only import its own subpackages, its manifest dependencies and `std:`/`base:`", self))
}

@(private="file")
resolve_foreign :: proc(inout sink: Sink, inout t: Tree, p: Package_Id, f: File_Id, fi: Foreign_Import_Decl) {
	own := t.packages[p].dir
	for i in 0..<int(fi.paths.count) {
		expr := t.files[f].syntax.links[int(fi.paths.first)+i]
		lit, is_lit := data(t.files[f], expr).(Basic_Lit)
		span := node_span(t.files[f], expr)
		if !is_lit || len(lit.text) < 2 {
			help(error(inout sink, "E0658", span, "the path of a `foreign import` has to be a string literal", "not supported by Safe Odin yet"), inout sink, "write the path out")
			continue
		}
		text := lit.text[1:len(lit.text)-1]
		if strings.has_prefix(text, "system:") {
			name := text[len("system:"):]
			if !is_library_name(name) {
				error(inout sink, "E0432", span, fmt.aprintf("`%s` is not the name of a system library", name), "expected a name such as `system:m`")
				continue
			}
			append(inout t.packages[p].libraries, name) // FTLC provides the OS's own libraries itself
			continue
		}
		if !strings.has_suffix(text, ".c") {
			help(error(inout sink, "E0432", span, fmt.aprintf("cannot link prebuilt library `%s`", text), "only vendored `.c` sources can be linked"), inout sink,
				"FTLC links only what it compiles: vendor the library's C sources inside this package")
			continue
		}
		canon, exists := canonical(join(own, text))
		if !exists && !is_absolute(text) {
			error(inout sink, "E0432", span, fmt.aprintf("C source `%s` does not exist", text), "not found")
			continue
		}
		if is_absolute(text) || parent_dir(canon) != own {
			violation(inout sink, span, fmt.aprintf("C source escapes package `%s`: `%s`", tree_path(t, p), text), "must sit next to the package's `.odin` files",
				"vendor the C source inside the subpackage that owns it")
			continue
		}
		known := false
		for source in t.packages[p].c_sources { if source == canon { known = true } }
		if known { continue }
		index := len(t.packages[p].c_sources)
		visited: map[string]bool
		source := strings.leak(sink canon)
		append(inout t.packages[p].c_sources, source)
		collect_c(inout t.packages[p], inout visited, source, index)
	}
}

@(private="file")
is_library_name :: proc(name: string) -> bool {
	for i in 0..<len(name) {
		c := name[i]
		if !(c == '_' || c == '-' && name[0] != '-' || c == '.' || c == '+' || c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') { return false }
	}
	return name != ""
}

// Subpackages nobody imports still have to obey the tree rule, and `odin test` runs their tests.
@(private="file")
discover_unimported :: proc(inout sink: Sink, inout host: $H, inout l: Loader(H), inout t: Tree, p: Package_Id) {
	own, shown, rel := t.packages[p].dir, t.packages[p].display, t.packages[p].rel
	entries, err := fs.read_directory(own)
	if err != .None { return }
	for e in entries {
		if e.kind != .Directory || strings.has_prefix(e.name, ".") || e.name == "build" { continue }
		dir := join(own, e.name)
		if dir in l.loaded || !is_package_home(dir) { continue }
		taken := false
		for c in t.packages[p].children {
			if c.name != e.name { continue }
			taken = true
			help(error(inout sink, "E0428", c.at, fmt.aprintf("two different packages would be mounted as `%s.%s`", tree_path(t, p), e.name), fmt.aprintf("this is `%s`", t.packages[c.pkg].display)), inout sink,
				fmt.aprintf("the subpackage `%s` already has that name; rename one of them", join(shown, e.name)))
		}
		if taken { continue }
		name := strings.leak(clone(e.name))
		child := load_package(inout sink, inout host, inout l, inout t, p, name, strings.leak(sink dir), strings.leak(join(shown, name)), below(rel, name), Span{})
		if child != 0 { append(inout t.packages[p].children, Child{name, child, false, Span{}}) }
	}
}
