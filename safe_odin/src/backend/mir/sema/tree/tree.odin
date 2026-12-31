// The strict downward-only package tree.
//
// A package may depend on its own subpackages, on dependencies its own manifest mounts under it,
// and on the implicit bottom layer. Every other edge is a hard error[E0101], reported before any
// type checking happens. Packages are returned bottom-up: children always precede their parent.
package tree

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "frontend"

// The implicit bottom layer, importable from every package.
BOTTOM_LAYER := [?]string{"base", "std", "core"}

// What the resolver needs to know about a manifest. The package manager lives in another branch of
// the compiler's own tree, so the root converts between the two.
Dependency :: struct {
	name:      string,
	path:      string, // set for `{ path = "..." }`
	name_span: Span,
	path_span: Span,
	is_git:    bool,
	index:     int,    // position in the package manager's list
}

Manifest :: struct {
	found:        bool,
	name:         string,
	dependencies: []Dependency,
	data:         rawptr, // owned by the package manager
}

Config :: struct {
	sink:          ^Sink,
	collections:   map[string]string, // `-collection:name=dir`, honoured for the root package only
	root_display:  string,            // how the root directory is spelled in diagnostics
	load_manifest: proc(user: rawptr, dir, display: string) -> (Manifest, bool),
	// Returns the immutable cache directory of a git dependency mounted at `mount`.
	fetch:         proc(user: rawptr, manifest: Manifest, dep: Dependency, mount: string) -> (dir: string, ok: bool),
	// Returns the directory with the sources of `std:<name>`; `known` is false if it has none.
	library:       proc(user: rawptr, name: string) -> (dir: string, known: bool, err: string),
	user:          rawptr,
}

Import :: struct {
	name:   string,   // name bound in the importing file
	pkg:    ^Package, // nil if all of it is built into the compiler
	bottom: string,   // e.g. "std:fmt", for the bottom layer
	span:   Span,
}

Child :: struct {
	name:     string,
	pkg:      ^Package,
	imported: bool, // false for subpackages that only `check` and `test` look at
	at:       Span, // the first import
}

Package :: struct {
	dir:         string, // canonical directory holding the .odin files
	home:        string, // canonical directory holding odin.toml; differs from `dir` with a src/ layout
	display:     string,
	rel:         string, // path relative to the root package, used in panic locations
	path:        []string, // canonical tree path, e.g. {"app", "a", "json"}
	parent:      ^Package,
	children:    [dynamic]Child,
	files:       [dynamic]^File,
	imports:     map[^File][dynamic]Import,
	manifest:    Manifest,
	libraries:   [dynamic]string, // system libraries named by `foreign import`
	c_sources:   [dynamic]string, // vendored C named by `foreign import`
	c_files:     [dynamic]C_File, // these, and what they include from the package
	c_scan:      C_Scan,
	source_hash: string,
	reachable:   bool, // reachable from the root through imports
	library:     bool, // part of `std:`; the root of a tree of its own
}

Tree :: struct {
	root:  ^Package,
	order: [dynamic]^Package, // bottom-up
	library: map[string]^Package, // the `std:` packages in use, by name; nil if one failed to load
}

tree_path :: proc(p: ^Package) -> string {
	return strings.join(p.path, ".")
}

// Where the dependency `name` of `p` is mounted, seen from the root package. The root's own name is
// left out: it may be that of the directory the project happens to be checked out into.
mount_path :: proc(p: ^Package, name: string) -> string {
	if p.parent == nil { return name }
	return strings.concatenate({strings.join(p.path[1:], "."), ".", name})
}

@(private)
Loader :: struct {
	using config: Config,
	tree:         ^Tree,
	stack:        [dynamic]string, // canonical directories being loaded
	loaded:       map[string]bool, // canonical directories loaded anywhere
}

load :: proc(config: Config, dir: string) -> (t: ^Tree, ok: bool) {
	l := Loader{config = config}
	t = new(Tree)
	l.tree = t
	canon, exists := canonical(dir)
	if !exists || !os.is_dir(canon) {
		error(l.sink, "E0432", {}, fmt.aprintf("package directory `%s` does not exist", dir))
		return t, false
	}
	t.root = load_package(&l, nil, "", canon, config.root_display, "", {})
	if t.root == nil {
		return t, false
	}
	mark_reachable(t.root)
	return t, error_count(l.sink^) == 0
}

@(private)
mark_reachable :: proc(p: ^Package) {
	p.reachable = true
	for c in p.children {
		if c.imported { mark_reachable(c.pkg) }
	}
}

@(private)
has_odin_files :: proc(dir: string) -> bool {
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil { return false }
	for info in infos {
		if is_source_name(info.name) && info.type != .Directory { return true }
	}
	return false
}

// Editors keep locks and backups in dot files.
@(private)
is_source_name :: proc(name: string) -> bool {
	return strings.has_suffix(name, ".odin") && !strings.has_prefix(name, ".")
}

// Whether `dir` is the home of a package, in either layout.
@(private)
is_package_home :: proc(dir: string) -> bool {
	return has_odin_files(dir) || has_odin_files(join(dir, "src"))
}

@(private)
host_suffix_matches :: proc(name: string) -> bool {
	parts := strings.split(strings.trim_suffix(name, ".odin"), "_")
	if len(parts) < 2 { return true }
	Name :: struct { text: string, active: bool }
	oses := [?]Name{
		{"windows", ODIN_OS == .Windows}, {"darwin", ODIN_OS == .Darwin}, {"linux", ODIN_OS == .Linux}, {"essence", false}, {"freebsd", ODIN_OS == .FreeBSD},
		{"openbsd", ODIN_OS == .OpenBSD}, {"netbsd", ODIN_OS == .NetBSD}, {"haiku", false}, {"wasi", false}, {"js", false}, {"orca", false}, {"freestanding", false},
	}
	arches := [?]Name{
		{"amd64", ODIN_ARCH == .amd64}, {"i386", ODIN_ARCH == .i386}, {"arm32", ODIN_ARCH == .arm32}, {"arm64", ODIN_ARCH == .arm64},
		{"wasm32", false}, {"wasm64p32", false}, {"riscv64", ODIN_ARCH == .riscv64},
	}
	find :: proc(names: []Name, text: string) -> (active, found: bool) {
		for n in names { if strings.equal_fold(n.text, text) { return n.active, true } }
		return
	}
	last := parts[len(parts)-1]
	before := parts[len(parts)-2] if len(parts) > 2 else ""
	if active, is_os := find(oses[:], last); is_os {
		arch, has_arch := find(arches[:], before)
		return active && (arch || !has_arch)
	}
	if active, is_arch := find(arches[:], last); is_arch {
		os_active, has_os := find(oses[:], before)
		return active && (os_active || !has_os)
	}
	return true
}

// Whether the entry at `path` really is inside `dir`, and not a link to somewhere else.
@(private)
stays_in :: proc(path, dir: string) -> bool {
	canon, exists := canonical(path)
	return exists && parent_dir(canon) == dir
}

@(private)
file_escapes :: proc(l: ^Loader, display: string) {
	violation(l.sink, Span{display, 0, 0}, fmt.aprintf("canonical path of `%s` escapes the package's subtree", display),
		"", "copy the file into the package, or turn it into a subpackage or a manifest dependency")
}

@(private)
load_package :: proc(l: ^Loader, parent: ^Package, name, home, display, rel: string, at: Span) -> ^Package {
	p := new(Package)
	p.parent = parent
	p.home = home
	p.dir = home
	p.display = display
	p.rel = rel
	p.library = parent == nil && strings.has_prefix(rel, "std:")

	manifest_path := join(home, "odin.toml")
	if _, missing := os.lstat(manifest_path, context.allocator); missing == nil && !stays_in(manifest_path, home) {
		file_escapes(l, join(display, "odin.toml"))
		return nil
	}
	manifest, manifest_ok := l.load_manifest(l.user, home, join(display, "odin.toml"))
	p.manifest = manifest
	if !manifest_ok {
		return nil
	}

	// A `src/` layout keeps the manifest one level above the sources.
	if !has_odin_files(home) {
		src := join(home, "src")
		canon, exists := canonical(src)
		if exists && canon != src {
			violation(l.sink, at, fmt.aprintf("canonical path escapes `%s`: `%s/src`", display, display), fmt.aprintf("symlink resolves to `%s`", canon),
				"keep the sources inside the package's own directory")
			return nil
		}
		if exists && has_odin_files(src) {
			p.dir = src
			p.display = join(display, "src")
			p.rel = join(rel, "src") if rel != "" else "src"
		} else {
			error(l.sink, "E0432", at, fmt.aprintf("package `%s` contains no `.odin` files", display), "imported here")
			return nil
		}
	}

	path: [dynamic]string
	if parent != nil {
		append(&path, ..parent.path)
		append(&path, name)
	} else {
		append(&path, rel if p.library else manifest.name if manifest.name != "" else base_name(home))
	}
	p.path = path[:]

	for dir in l.stack {
		if dir == p.dir {
			violation(l.sink, at, "self-import forbidden: the package would contain itself", "this resolves back to the importing package",
				"remove the import; declarations of the same package are already in scope")
			return nil
		}
	}
	append(&l.stack, p.dir)
	defer pop(&l.stack)
	l.loaded[p.dir], l.loaded[p.home] = true, true

	parse_ok := load_files(l, p)
	if !check_manifest(l, p) { parse_ok = false }
	for file in p.files {
		resolve_imports(l, p, file)
	}
	if parse_ok {
		discover_unimported(l, p)
	}
	append(&l.tree.order, p)
	return p
}

@(private)
load_files :: proc(l: ^Loader, p: ^Package) -> bool {
	infos, err := os.read_all_directory_by_path(p.dir, context.allocator)
	if err != nil {
		error(l.sink, "E0432", {}, fmt.aprintf("cannot read directory `%s`", p.display))
		return false
	}
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	ok := true
	digest: strings.Builder
	for info in infos {
		is_odin := is_source_name(info.name)
		is_c := strings.has_suffix(info.name, ".c") || strings.has_suffix(info.name, ".h")
		if !is_odin && !is_c || info.type == .Directory { continue }
		if is_odin && !host_suffix_matches(info.name) { continue }
		path := join(p.dir, info.name)
		display := join(p.display, info.name)
		if !stays_in(path, p.dir) {
			file_escapes(l, display)
			ok = false
			continue
		}
		data, read_err := os.read_entire_file(path, context.allocator)
		if read_err != nil {
			error(l.sink, "E0432", {}, fmt.aprintf("cannot read `%s`", display))
			ok = false
			continue
		}
		fmt.sbprintf(&digest, "%s %d\n%s\n", info.name, len(data), string(data))
		if !is_odin {
			visited: map[string]bool
			if !follow_includes(l, p, path, display, string(data), &digest, &visited) { ok = false }
			continue
		}

		file, parsed := frontend.parse_file(l.sink, path, info.name, display, string(data))
		if !parsed {
			ok = false
			// Keep the imports that did parse: tree violations are worth reporting either way.
		} else if !file.for_host {
			continue
		}
		append(&p.files, new_clone(file))
	}
	p.source_hash = digest_string(strings.to_string(digest))
	return ok
}

C_File :: struct {
	text:   string,
	source: int, // index of the C source it was first included from
}

// Where the C compiler finds an included file: `path` as it is spelled, `canon` as it really is.
// Both are empty for a file it would have to look for outside the package. `why` says what is wrong
// with the include, if anything.
@(private)
include_path :: proc(p: ^Package, from: string, name: C_Token) -> (path, canon, why: string) {
	LEAVES :: "leaves the package's directory"
	if is_absolute(name.text) { return "", "", LEAVES }
	spelled, _ := strings.replace_all(name.text, "\\", "/")
	parts := strings.split(spelled, "/")
	if name.kind == .System_Header {
		for part in parts { if part == ".." { return "", "", LEAVES } }
		return
	}
	dir := parent_dir(from)
	at := dir
	for part, i in parts {
		if part == "" || part == "." { continue }
		next, exists := parent_dir(at), true
		if part != ".." { next, exists = canonical(join(at, part)) }
		if !exists {
			// A system header after all, or the C compiler's error to report, unless it points outside.
			if t := join(dir, spelled); t != p.home && !is_inside(t, p.home) { return "", "", LEAVES }
			return
		}
		if next != p.home && !is_inside(next, p.home) {
			return "", "", LEAVES if part == ".." else fmt.aprintf("resolves to `%s`", next)
		}
		if i == len(parts)-1 { path = join(at, part) }
		at = next
	}
	canon = at
	if path == "" { path = canon }
	for up := parent_dir(canon); up != p.home && is_inside(up, p.home); up = parent_dir(up) {
		if up != p.dir && is_package_home(up) { return "", "", "belongs to a subpackage" }
	}
	return
}

// C sources belong to their package as much as Odin sources do: what they include by name has to
// lie inside it, outside of its subpackages, and is part of what identifies the package.
@(private)
follow_includes :: proc(l: ^Loader, p: ^Package, path, display, text: string, digest: ^strings.Builder, visited: ^map[string]bool) -> bool {
	if visited[path] { return true }
	visited[path] = true
	ok := true
	tokens := c_tokens(text)
	if at, found := c_assembler_include(tokens); found {
		add_source(l.sink, display, display, text)
		violation(l.sink, Span{display, at.start, at.end}, fmt.aprintf("inline assembly in package `%s` reads a file", tree_path(p)), "cannot be checked to lie inside the package",
			"use `#embed`, which can")
		ok = false
	}
	for inc in c_includes(tokens) {
		span := Span{display, inc.name.start, inc.name.end}
		if inc.opaque {
			add_source(l.sink, display, display, text)
			help(error(l.sink, "E0658", span, "the file name is computed by a macro", "cannot be checked to lie inside the package"), l.sink, "write the file name out")
			ok = false
			continue
		}
		spelled, canon, why := include_path(p, path, inc.name)
		if why != "" {
			add_source(l.sink, display, display, text)
			violation(l.sink, span, fmt.aprintf("C include escapes package `%s`: `%s`", tree_path(p), inc.name.text), why,
				"vendor the file inside the package that includes it")
			ok = false
			continue
		}
		if canon == "" { continue }
		data, err := os.read_entire_file(canon, context.allocator)
		if err != nil { continue }
		inner := canon[len(p.home)+1:]
		fmt.sbprintf(digest, "%s %d\n%s\n", inner, len(data), string(data))
		if inc.embeds || inc.tests { continue }
		shown := join(p.display, canon[len(p.dir)+1:] if is_inside(canon, p.dir) else strings.concatenate({"../", inner}))
		if !follow_includes(l, p, spelled, shown, string(data), digest, visited) { ok = false }
	}
	return ok
}

// The text of a C source and of everything it includes from the package. Problems were reported
// when the package was loaded.
@(private)
collect_c :: proc(p: ^Package, path: string, source: int, visited: ^map[string]bool) {
	if visited[path] { return }
	visited[path] = true
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil { return }
	append(&p.c_files, C_File{string(data), source})
	for inc in c_includes(c_tokens(string(data))) {
		if inc.embeds || inc.tests || inc.opaque { continue }
		if spelled, canon, why := include_path(p, path, inc.name); why == "" && canon != "" { collect_c(p, spelled, source, visited) }
	}
}

digest_string :: proc(s: string) -> string {
	return string(hex.encode(hash.hash_string(.SHA256, s)))
}

violation :: proc(sink: ^Sink, span: Span, message, label_text, help_text: string) -> Diag_Id {
	return help(error(sink, "E0101", span, message, label_text), sink, help_text)
}

// Every `path` dependency must stay inside the declaring package, whether or not it is imported.
@(private)
check_manifest :: proc(l: ^Loader, p: ^Package) -> bool {
	ok := true
	for dep in p.manifest.dependencies {
		if dep.is_git { continue }
		if _, dep_ok := path_dependency(l, p, dep); !dep_ok { ok = false }
	}
	return ok
}

@(private)
path_dependency :: proc(l: ^Loader, p: ^Package, dep: Dependency) -> (dir: string, ok: bool) {
	HELP :: "move the dependency below this package's directory, or let the common ancestor own it and pass it down"
	raw := dep.path
	escapes := is_absolute(raw)
	for part in strings.split(normalize(raw), "/") {
		if part == ".." { escapes = true }
	}
	if escapes {
		violation(l.sink, dep.path_span, fmt.aprintf("manifest path escapes package root: `%s`", raw),
			fmt.aprintf("`%s` may only mount directories inside itself", tree_path(p)), HELP)
		return
	}
	target := join(p.home, raw)
	canon, exists := canonical(target)
	if !exists {
		error(l.sink, "E0432", dep.path_span, fmt.aprintf("dependency directory `%s` does not exist", raw), "declared here")
		return
	}
	if !is_inside(canon, p.home) {
		violation(l.sink, dep.path_span, fmt.aprintf("manifest path escapes package root: `%s` leads to `%s`", raw, canon),
			"a symlink takes this path outside the package", HELP)
		return
	}
	// Reaching through another package's directory would bypass its encapsulation.
	for up := parent_dir(canon); is_inside(up, p.home) && up != p.dir; up = parent_dir(up) {
		if is_package_home(up) || os.exists(join(up, "odin.toml")) {
			violation(l.sink, dep.path_span, fmt.aprintf("manifest path `%s` reaches a private subpackage of `%s`", raw, base_name(up)),
				"bypasses the package that owns it", fmt.aprintf("depend on `%s` and let it re-export what you need", base_name(up)))
			return
		}
	}
	return canon, true
}

@(private)
resolve_imports :: proc(l: ^Loader, p: ^Package, file: ^File) {
	list: [dynamic]Import
	names: map[string]Span
	for n in nodes(file, file.syntax.imports) {
		decl := data(file, n).(Import_Decl)
		raw := decl.path
		span := Span{file.path, decl.path_start, decl.path_start+max(1, len(raw))}
		if len(raw) < 2 { continue }
		text := raw[1:len(raw)-1]
		imp, ok := resolve_import(l, p, text, span)
		if !ok { continue }
		imp.span = span
		if decl.name != "" {
			imp.name = decl.name
		}
		if imp.bottom != "" && !strings.has_prefix(imp.bottom, "base:") {
			imp.pkg = load_library(l, p, file, imp.bottom[strings.index_byte(imp.bottom, ':')+1:], imp.name, span) or_continue
		}
		if previous, dup := names[imp.name]; dup && imp.name != "_" {
			label(error(l.sink, "E0428", span, fmt.aprintf("the name `%s` is imported twice in this file", imp.name), "imported again here"), l.sink,
				previous, "first imported here")
			continue
		}
		names[imp.name] = span
		append(&list, imp)
	}
	for decl in nodes(file, file.syntax.decls) {
		if fi, is_foreign := data(file, decl).(Foreign_Import_Decl); is_foreign {
			resolve_foreign(l, p, file, fi)
		}
		reject_conditional_foreign(l, file, decl, false)
	}
	p.imports[file] = list
}

// The tree is settled before any constant is evaluated, so what to link cannot depend on one.
@(private)
reject_conditional_foreign :: proc(l: ^Loader, file: ^File, s: Node_Id, inside: bool) {
	#partial switch x in data(file, s) {
	case When_Stmt:
		reject_conditional_foreign(l, file, x.body, true)
		reject_conditional_foreign(l, file, x.else_stmt, true)
	case Block_Stmt: if inside { for y in nodes(file, x.stmts) { reject_conditional_foreign(l, file, y, true) } }
	case Foreign_Import_Decl:
		if inside {
			help(error(l.sink, "E0658", node_span(file, s), "`foreign import` inside `when`: not supported by Safe Odin yet", "unsupported"), l.sink,
				"move it into a file of its own with a suffix such as `_linux.odin` or `_windows.odin`")
		}
	}
}

@(private)
resolve_import :: proc(l: ^Loader, p: ^Package, text: string, span: Span) -> (imp: Import, ok: bool) {
	self := tree_path(p)
	if colon := strings.index_byte(text, ':'); colon >= 0 && text[:colon] in l.collections {
		return resolve_collection(l, p, text[:colon], text[colon+1:], text, span)
	}
	if is_absolute(text) {
		violation(l.sink, span, fmt.aprintf("absolute import path forbidden: `%s`", text), "leaves the package tree",
			fmt.aprintf("place the package under `%s/`, or declare it in `%s/odin.toml`", self, self))
		return
	}
	if colon := strings.index_byte(text, ':'); colon >= 0 {
		return resolve_collection(l, p, text[:colon], text[colon+1:], text, span)
	}

	parts := strings.split(strings.trim_prefix(normalize_import(text), "./"), "/")
	for part in parts {
		if part == ".." {
			report_upward(l, p, text, parts, span)
			return
		}
	}
	if len(parts) == 1 && (parts[0] == "." || parts[0] == "") {
		violation(l.sink, span, fmt.aprintf("self-import forbidden: `%s`", text), fmt.aprintf("this is `%s` itself", self),
			"remove the import; declarations of the same package are already in scope")
		return
	}
	if len(parts) > 1 {
		violation(l.sink, span, fmt.aprintf("nested subpackage bypasses `%s`: `%s`", parts[0], text),
			fmt.aprintf("`%s` may only import its direct subpackages", self),
			fmt.aprintf("import \"%s\" and have it re-export what you need, e.g. `name :: %s.name`", parts[0], parts[len(parts)-1]))
		return
	}

	name := parts[0]
	local_dir := find_subdirectory(p.dir, name)
	for dep in p.manifest.dependencies {
		if dep.name != name { continue }
		dir: string
		if dep.is_git {
			stored := l.fetch(l.user, p.manifest, dep, mount_path(p, name)) or_return
			dir = canonical(stored) or_return
		} else {
			dir = path_dependency(l, p, dep) or_return
		}
		if local_dir != "" && dir != join(p.dir, local_dir) {
			label(error(l.sink, "E0428", span, fmt.aprintf("`%s` is both a subpackage and a manifest dependency", name), "ambiguous import"), l.sink,
				dep.name_span, "dependency declared here")
			return
		}
		rel := name if p.rel == "" else join(p.rel, name)
		if !dep.is_git { rel = join(p.rel, dep.path) if p.dir == p.home else join(parent_rel(p), dep.path) }
		display := dir if dep.is_git else join(p.display if p.dir == p.home else parent_dir_rel(p.display), dep.path)
		return mount(l, p, name, dir, display, rel, span)
	}
	if local_dir == "" {
		d := error(l.sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), fmt.aprintf("no subpackage `%s` in `%s`", name, self))
		help(d, l.sink, fmt.aprintf("create `%s/`, or add `%s` with `odin add`", join(p.display, name), name))
		return
	}
	dir := join(p.dir, name)
	canon, exists := canonical(dir)
	if !exists {
		error(l.sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), "broken symlink")
		return
	}
	if canon == p.dir {
		violation(l.sink, span, fmt.aprintf("self-import forbidden: `%s` is a symlink to the importing package", text), "leads back to this package",
			"remove the import; declarations of the same package are already in scope")
		return
	}
	if parent_dir(canon) != p.dir {
		violation(l.sink, span, fmt.aprintf("canonical path escapes `%s` subtree: `%s`", strings.join(p.path, "/"), text),
			fmt.aprintf("symlink resolves to `%s`", canon),
			"symlinks may not reach outside the importing package's own subpackages; mount shared code through the common parent")
		return
	}
	return mount(l, p, name, canon, join(p.display, name), join(p.rel, name) if p.rel != "" else name, span)
}

@(private)
parent_rel :: proc(p: ^Package) -> string {
	return parent_dir_rel(p.rel)
}

@(private)
parent_dir_rel :: proc(s: string) -> string {
	i := strings.last_index_byte(s, '/')
	return s[:i] if i >= 0 else "."
}

// Keeps `..` visible: cleaning `a/../b` first would hide the traversal.
@(private)
normalize_import :: proc(text: string) -> string {
	s, _ := strings.replace_all(text, "\\", "/")
	parts: [dynamic]string
	for part, i in strings.split(s, "/") {
		if part == "" || (part == "." && i > 0) { continue }
		append(&parts, part)
	}
	for len(parts) > 1 && parts[0] == "." { ordered_remove(&parts, 0) }
	return strings.join(parts[:], "/")
}

// Exact-case lookup, so a tree that resolves on Linux resolves identically on macOS and Windows.
@(private)
find_subdirectory :: proc(dir, name: string) -> string {
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil { return "" }
	for info in infos {
		if info.name == name && (info.type == .Directory || info.type == .Symlink) { return name }
	}
	return ""
}

@(private)
mount :: proc(l: ^Loader, p: ^Package, name, dir, display, rel: string, span: Span) -> (imp: Import, ok: bool) {
	for &c in p.children {
		if c.name != name { continue }
		if c.pkg.home != dir {
			label(error(l.sink, "E0428", span, fmt.aprintf("two different packages would be mounted as `%s.%s`", tree_path(p), name), fmt.aprintf("this is `%s`", display)), l.sink,
				c.at, fmt.aprintf("already taken by `%s`", c.pkg.display))
			return
		}
		return Import{name = name, pkg = c.pkg}, true
	}
	child := load_package(l, p, name, dir, display, rel, span)
	if child == nil { return }
	append(&p.children, Child{name, child, true, span})
	return Import{name = name, pkg = child}, true
}

@(private)
resolve_collection :: proc(l: ^Loader, p: ^Package, collection, path, text: string, span: Span) -> (imp: Import, ok: bool) {
	for b in BOTTOM_LAYER {
		if collection == b {
			return Import{name = path[strings.last_index_byte(path, '/')+1:], bottom = text}, true
		}
	}
	self := tree_path(p)
	dir, known := l.collections[collection]
	if p.parent != nil {
		d := violation(l.sink, span, fmt.aprintf("undeclared collection `%s` in subpackage `%s`", collection, self),
			"only the root package may use `-collection:` mappings",
			fmt.aprintf("declare `%s` under [dependencies] in `%s`", base_name(path), join(p.display, "odin.toml")))
		if known { note(d, l.sink, fmt.aprintf("`-collection:%s=%s` is visible to the root package only", collection, dir)) }
		return
	}
	if !known {
		violation(l.sink, span, fmt.aprintf("undeclared collection `%s`", collection), "not part of the package tree",
			fmt.aprintf("declare the package under [dependencies], or pass `-collection:%s=<dir>`", collection))
		return
	}
	for part in strings.split(normalize_import(path), "/") {
		if part == ".." || part == "." || part == "" {
			violation(l.sink, span, fmt.aprintf("collection path escapes its root: `%s`", text), "parent traversal forbidden (`..`)", "name a package inside the collection")
			return
		}
	}
	base, base_ok := canonical(dir)
	canon, exists := canonical(join(dir, path))
	if !base_ok || !exists {
		error(l.sink, "E0432", span, fmt.aprintf("unresolved import `%s`", text), fmt.aprintf("not found in `%s`", dir))
		return
	}
	if !is_inside(canon, base) {
		violation(l.sink, span, fmt.aprintf("collection path escapes its root: `%s`", text), fmt.aprintf("resolves to `%s`", canon), "name a package inside the collection")
		return
	}
	// Reaching through another package's directory would bypass its encapsulation.
	for up := parent_dir(canon); up == base || is_inside(up, base) || is_inside(up, p.home); up = parent_dir(up) {
		if up == p.dir || up == p.home || !is_package_home(up) && !os.exists(join(up, "odin.toml")) { continue }
		violation(l.sink, span, fmt.aprintf("`%s` is a private subpackage of `%s`", text, base_name(up)), "bypasses the package that owns it",
			fmt.aprintf("import `%s` and let it re-export what you need", base_name(up)))
		return
	}
	name := base_name(path)
	return mount(l, p, name, canon, join(dir, path), name, span)
}

// The bottom layer. Part of it is built into the compiler, the rest are packages like any other,
// except that they are the bottom: they cannot see one another, only what is built in. Where a
// name has both halves, the package is only loaded for a file that asks for something of it.
@(private)
load_library :: proc(l: ^Loader, p: ^Package, file: ^File, name, bound: string, span: Span) -> (pkg: ^Package, ok: bool) {
	if p.library || !uses_package(file, name, bound) { return nil, true }
	if found, loaded := l.tree.library[name]; loaded { return found, found != nil }
	dir, known, why := l.library(l.user, name)
	if !known { return nil, true }
	if why != "" {
		error(l.sink, "E0463", span, fmt.aprintf("cannot use `std:%s`: %s", name, why), "required here")
	} else if canon, exists := canonical(dir); exists {
		spelled := strings.concatenate({"std:", name})
		saved := l.stack
		l.stack = {}
		pkg = load_package(l, nil, "", canon, spelled, spelled, span)
		l.stack = saved
	}
	l.tree.library[strings.clone(name)] = pkg
	return pkg, pkg != nil
}

@(private)
uses_package :: proc(file: ^File, name, bound: string) -> bool {
	if name != "fmt" && name != "os" { return true }
	for node in file.syntax.nodes {
		x := node.data.(Selector_Expr) or_continue
		if name_of(file, x.expr) == bound && !is_built_in(name, name_of(file, x.field)) { return true }
	}
	return false
}

// What the type checker provides under the names of packages that also have sources.
is_built_in :: proc(name, member: string) -> bool {
	if name == "os" { return member == "exit" }
	verb := member
	for prefix in ([]string{"sb", "a", "t", "e"}) { if strings.has_prefix(member, prefix) { verb = member[len(prefix):]; break } }
	return verb == "print" || verb == "println" || verb == "printf" || verb == "printfln"
}

@(private)
report_upward :: proc(l: ^Loader, p: ^Package, text: string, parts: []string, span: Span) {
	self := tree_path(p)
	ups := 0
	for part in parts {
		if part != ".." { break }
		ups += 1
	}
	rest := parts[ups:]
	kind, label_text: string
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
	for _ in 0..<max(ups, 1) {
		if common.parent != nil { common = common.parent }
	}
	remedy := fmt.aprintf("let `%s` import both packages and wire them together with parameters, procedure values or `$T`", tree_path(common))
	if len(rest) == 0 {
		remedy = fmt.aprintf("pass what `%s` needs from `%s` as parameters, procedure values or `$T`, or move it into a subpackage of `%s`",
			self, tree_path(common), self)
	}
	d := violation(l.sink, span, fmt.aprintf("%s: `%s`", kind, text), label_text, remedy)
	note(d, l.sink, fmt.aprintf("`%s` may only import its own subpackages, its manifest dependencies and `std:`/`base:`", self))
}

@(private)
resolve_foreign :: proc(l: ^Loader, p: ^Package, file: ^File, fi: Foreign_Import_Decl) {
	for expr in nodes(file, fi.paths) {
		lit, is_lit := data(file, expr).(Basic_Lit)
		span := node_span(file, expr)
		if !is_lit || len(lit.text) < 2 {
			help(error(l.sink, "E0658", span, "the path of a `foreign import` has to be a string literal", "not supported by Safe Odin yet"), l.sink, "write the path out")
			continue
		}
		text := lit.text[1:len(lit.text)-1]
		if strings.has_prefix(text, "system:") {
			name := text[len("system:"):]
			ok := name != ""
			for c in name { ok &&= c == '_' || c == '-' && name[0] != '-' || c == '.' || c == '+' || c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' }
			if !ok {
				error(l.sink, "E0432", span, fmt.aprintf("`%s` is not the name of a system library", name), "expected a name such as `system:m`")
				continue
			}
			append(&p.libraries, name) // FTLC provides the OS's own libraries itself
			continue
		}
		if !strings.has_suffix(text, ".c") {
			help(error(l.sink, "E0432", span, fmt.aprintf("cannot link prebuilt library `%s`", text), "only vendored `.c` sources can be linked"), l.sink,
				"FTLC links only what it compiles: vendor the library's C sources inside this package")
			continue
		}
		path := join(p.dir, text)
		canon, exists := canonical(path)
		if !exists && !is_absolute(text) {
			error(l.sink, "E0432", span, fmt.aprintf("C source `%s` does not exist", text), "not found")
			continue
		}
		if is_absolute(text) || parent_dir(canon) != p.dir {
			violation(l.sink, span, fmt.aprintf("C source escapes package `%s`: `%s`", tree_path(p), text), "must sit next to the package's `.odin` files",
				"vendor the C source inside the subpackage that owns it")
			continue
		}
		if !slice.contains(p.c_sources[:], canon) {
			append(&p.c_sources, canon)
			visited: map[string]bool
			collect_c(p, canon, len(p.c_sources)-1, &visited)
		}
	}
}

// Subpackages nobody imports still have to obey the tree rule, and `odin test` runs their tests.
@(private)
discover_unimported :: proc(l: ^Loader, p: ^Package) {
	infos, err := os.read_all_directory_by_path(p.dir, context.allocator)
	if err != nil { return }
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	for info in infos {
		if info.type != .Directory || strings.has_prefix(info.name, ".") || info.name == "build" { continue }
		dir := join(p.dir, info.name)
		if l.loaded[dir] || !is_package_home(dir) { continue }
		taken := false
		for c in p.children {
			if c.name != info.name { continue }
			taken = true
			help(error(l.sink, "E0428", c.at, fmt.aprintf("two different packages would be mounted as `%s.%s`", tree_path(p), info.name), fmt.aprintf("this is `%s`", c.pkg.display)), l.sink,
				fmt.aprintf("the subpackage `%s` already has that name; rename one of them", join(p.display, info.name)))
		}
		if taken { continue }
		child := load_package(l, p, info.name, dir, join(p.display, info.name), join(p.rel, info.name) if p.rel != "" else info.name, {})
		if child != nil {
			append(&p.children, Child{info.name, child, false, {}})
		}
	}
}
