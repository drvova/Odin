// The strict downward-only package tree.
//
// A package may depend on its own subpackages, on dependencies its own manifest mounts under it,
// and on the implicit bottom layer. Every other edge is a hard error[E0101], reported before any
// type checking happens. Packages are returned bottom-up: children always precede their parent.
package tree

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:odin/ast"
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
	user:          rawptr,
}

Import :: struct {
	name:   string,   // name bound in the importing file
	pkg:    ^Package, // nil for the bottom layer
	bottom: string,   // e.g. "std:fmt"
	decl:   ^ast.Import_Decl,
	span:   Span,
}

Child :: struct {
	name:     string,
	pkg:      ^Package,
	imported: bool, // false for subpackages that only `check` and `test` look at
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
	c_sources:   [dynamic]string, // vendored C named by `foreign import`
	source_hash: string,
	reachable:   bool, // reachable from the root through imports
}

Tree :: struct {
	root:  ^Package,
	order: [dynamic]^Package, // bottom-up
}

tree_path :: proc(p: ^Package) -> string {
	return strings.join(p.path, ".")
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
	return t, error_count(l.sink) == 0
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
		if strings.has_suffix(info.name, ".odin") && info.type != .Directory { return true }
	}
	return false
}

@(private)
host_suffix_matches :: proc(name: string) -> bool {
	stem := strings.trim_suffix(name, ".odin")
	Suffix :: struct { text: string, active: bool }
	for s in ([]Suffix{{"_linux", ODIN_OS == .Linux}, {"_windows", ODIN_OS == .Windows}, {"_darwin", ODIN_OS == .Darwin}}) {
		if strings.has_suffix(stem, s.text) { return s.active }
	}
	return true
}

@(private)
load_package :: proc(l: ^Loader, parent: ^Package, name, home, display, rel: string, at: Span) -> ^Package {
	p := new(Package)
	p.parent = parent
	p.home = home
	p.dir = home
	p.display = display
	p.rel = rel

	manifest, manifest_ok := l.load_manifest(l.user, home, join(display, "odin.toml"))
	p.manifest = manifest
	if !manifest_ok {
		return nil
	}

	// A `src/` layout keeps the manifest one level above the sources.
	if !has_odin_files(home) {
		src := join(home, "src")
		canon, exists := canonical(src)
		if exists && canon == src && has_odin_files(src) {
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
		append(&path, manifest.name if manifest.name != "" else base_name(home))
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
	l.loaded[p.dir] = true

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
		is_odin := strings.has_suffix(info.name, ".odin")
		is_c := strings.has_suffix(info.name, ".c") || strings.has_suffix(info.name, ".h")
		if !is_odin && !is_c || info.type == .Directory { continue }
		if is_odin && !host_suffix_matches(info.name) { continue }
		path := join(p.dir, info.name)
		display := join(p.display, info.name)
		canon, exists := canonical(path)
		if !exists || parent_dir(canon) != p.dir {
			violation(l.sink, Span{display, 0, 0}, fmt.aprintf("canonical path of `%s` escapes the package's subtree", display),
				"", "copy the file into the package, or turn it into a subpackage or a manifest dependency")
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
		if !is_odin { continue }

		file, parsed := frontend.parse_file(l.sink, path, info.name, display, string(data))
		if !parsed {
			ok = false
			// Keep the imports that did parse: tree violations are worth reporting either way.
		} else if !frontend.matches_host(file) {
			continue
		}
		append(&p.files, file)
	}
	p.source_hash = digest_string(strings.to_string(digest))
	return ok
}

digest_string :: proc(s: string) -> string {
	return string(hex.encode(hash.hash_string(.SHA256, s)))
}

violation :: proc(sink: ^Sink, span: Span, message, label_text, help_text: string) -> ^Diagnostic {
	return help(error(sink, "E0101", span, message, label_text), help_text)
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
		if has_odin_files(up) {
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
	for decl in file.ast.imports {
		span := token_span(file, decl.relpath)
		raw := decl.relpath.text
		if len(raw) < 2 { continue }
		text := raw[1:len(raw)-1]
		imp, ok := resolve_import(l, p, text, span)
		if !ok { continue }
		imp.decl = decl
		imp.span = span
		if decl.name.text != "" {
			imp.name = decl.name.text
		}
		if previous, dup := names[imp.name]; dup && imp.name != "_" {
			label(error(l.sink, "E0428", span, fmt.aprintf("the name `%s` is imported twice in this file", imp.name), "imported again here"),
				previous, "first imported here")
			continue
		}
		names[imp.name] = span
		append(&list, imp)
	}
	for decl in file.ast.decls {
		if fi, is_foreign := decl.derived.(^ast.Foreign_Import_Decl); is_foreign {
			resolve_foreign(l, p, file, fi)
		}
	}
	p.imports[file] = list
}

@(private)
resolve_import :: proc(l: ^Loader, p: ^Package, text: string, span: Span) -> (imp: Import, ok: bool) {
	self := tree_path(p)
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
			dir = l.fetch(l.user, p.manifest, dep, strings.join({self, name}, ".")) or_return
		} else {
			dir = path_dependency(l, p, dep) or_return
		}
		if local_dir != "" && dir != join(p.dir, local_dir) {
			label(error(l.sink, "E0428", span, fmt.aprintf("`%s` is both a subpackage and a manifest dependency", name), "ambiguous import"),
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
		help(d, fmt.aprintf("create `%s/`, or add `%s` with `odin add`", join(p.display, name), name))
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
		if c.name == name {
			return Import{name = name, pkg = c.pkg}, true
		}
	}
	child := load_package(l, p, name, dir, display, rel, span)
	if child == nil { return }
	append(&p.children, Child{name, child, true})
	return Import{name = name, pkg = child}, true
}

@(private)
resolve_collection :: proc(l: ^Loader, p: ^Package, collection, path, text: string, span: Span) -> (imp: Import, ok: bool) {
	for b in BOTTOM_LAYER {
		if collection == b {
			name := path[strings.last_index_byte(path, '/')+1:]
			return Import{name = name, bottom = text}, true
		}
	}
	self := tree_path(p)
	dir, known := l.collections[collection]
	if p.parent != nil {
		d := violation(l.sink, span, fmt.aprintf("undeclared collection `%s` in subpackage `%s`", collection, self),
			"only the root package may use `-collection:` mappings",
			fmt.aprintf("declare `%s` under [dependencies] in `%s`", base_name(path), join(p.display, "odin.toml")))
		if known { note(d, fmt.aprintf("`-collection:%s=%s` is visible to the root package only", collection, dir)) }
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
	name := base_name(path)
	return mount(l, p, name, canon, join(dir, path), name, span)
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
	note(d, fmt.aprintf("`%s` may only import its own subpackages, its manifest dependencies and `std:`/`base:`", self))
}

@(private)
resolve_foreign :: proc(l: ^Loader, p: ^Package, file: ^File, fi: ^ast.Foreign_Import_Decl) {
	for expr in fi.fullpaths {
		lit, is_lit := expr.derived.(^ast.Basic_Lit)
		if !is_lit || len(lit.tok.text) < 2 { continue }
		text := lit.tok.text[1:len(lit.tok.text)-1]
		span := node_span(file, expr)
		if strings.has_prefix(text, "system:") { continue } // FTLC provides the OS's own libraries itself
		if !strings.has_suffix(text, ".c") {
			help(error(l.sink, "E0432", span, fmt.aprintf("cannot link prebuilt library `%s`", text), "only vendored `.c` sources can be linked"),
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
		if l.loaded[dir] || !has_odin_files(dir) { continue }
		child := load_package(l, p, info.name, dir, join(p.display, info.name), join(p.rel, info.name) if p.rel != "" else info.name, {})
		if child != nil {
			append(&p.children, Child{info.name, child, false})
		}
	}
}
