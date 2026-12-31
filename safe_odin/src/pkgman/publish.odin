package pkgman

import "json"
import "semver"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"
import "tar"

// What `odin publish` sends: the same bytes for the same sources, wherever and whenever it is made.
Archive :: struct {
	name, version: string,
	bytes:         [dynamic]u8,
	checksum:      String,
	dependencies:  [dynamic]Dependency, // of every package in it
	paths:         [dynamic]String,     // of the files in it, below the package's directory
	listing:       String,              // the checksums, of the archive and of every file, as `sha256sum` writes them
}

make_archive :: proc(root: string, m: Manifest) -> (archive: Archive, err: String) {
	missing :: proc(key: string) -> String { return fmt.aprintf("%s needs a `%s` in [package]", MANIFEST, key) }
	switch {
	case m.name == "":              return Archive{}, missing("name")
	case m.version == "":           return Archive{}, missing("version")
	case m.description == "":       return Archive{}, missing("description")
	case m.license == "":           return Archive{}, missing("license")
	case !is_registry_name(m.name): return Archive{}, fmt.aprintf("`%s` cannot be the name of a package in a registry: use lowercase letters, digits and `_`, at most 64 of them", m.name)
	}
	if _, ok := semver.parse(m.version); !ok { return Archive{}, fmt.aprintf("`%s` is not a semantic version, such as `1.2.3`", m.version) }
	top := fmt.aprintf("%s-%s/", m.name, m.version)
	files: [dynamic]tar.File
	if failed := collect(inout files, root, "", top); failed != "" { return Archive{}, failed }
	bytes, refused := tar.write(files[:])
	if refused != "" { return Archive{}, refused }
	if len(bytes) > MAX_ARCHIVE { return Archive{}, fmt.aprintf("the package has more than %d MB", MAX_ARCHIVE>>20) }
	// What this compiler would not accept from others.
	if _, unreadable := tar.read(bytes[:]); unreadable != "" { return Archive{}, unreadable }
	sum := hash_bytes(bytes[:])
	out := Archive{name = m.name, version = m.version, checksum = sum, bytes = bytes}
	for f in files {
		if f.path[strings.last_index_byte(f.path, '/')+1:] != MANIFEST { continue }
		inner, problems := read_manifest(strings.leak(String(strings.from_bytes(f.data[:]))), strings.leak(String(f.path[len(top):])))
		if len(problems) > 0 { return Archive{}, fmt.aprintf("%s: %s", inner.display, problems[0].message) }
		for d in inner.dependencies {
			if d.git != "" { return Archive{}, fmt.aprintf("dependency `%s` in %s comes from git; a published package may only depend on packages in a registry and on its own directories", d.name, inner.display) }
			dep := d
			if dep.registry == "" { dep.registry = inner.registry if inner.registry != "" else m.registry }
			append(inout out.dependencies, dep)
		}
	}
	b := strings.builder_make()
	fmt.sbprintf(inout b, "%s  %s-%s.tar\n", out.checksum, m.name, m.version)
	for f in files {
		fmt.sbprintf(inout b, "%s  %s\n", hash_bytes(f.data[:]), f.path)
		append(inout out.paths, String(f.path[len(top):]))
	}
	out.listing = strings.finish(sink b)
	return out, ""
}

// Everything in the package's directory but what is hidden, what was built, and its lockfile.
@(private)
collect :: proc(inout files: [dynamic]tar.File, root, rel, top: string, is_output := false) -> String {
	dir := fmt.aprintf("%s/%s", root, rel)
	entries, unread := fs.read_directory(dir)
	if unread != .None { return fmt.aprintf("cannot read `%s`", dir) }
	is_package := false // so `build` in there is the compiler's
	for e in entries { is_package ||= e.name == MANIFEST || e.kind == .File && strings.has_suffix(e.name, ".odin") }
	for e in entries {
		path := fmt.aprintf("%s%s", rel, e.name)
		if strings.has_prefix(e.name, ".") || e.name == LOCKFILE || is_package && e.name == "build" && !has_sources(fmt.aprintf("%s/build", dir)) || is_output && is_built(e.name) { continue }
		#partial switch e.kind {
		case .Directory:
			if failed := collect(inout files, root, fmt.aprintf("%s/", path), top, is_package && e.name == "build"); failed != "" { return failed }
		case .File:
			data, unreadable := fs.read_entire_file(fmt.aprintf("%s/%s", root, path))
			if unreadable != .None { return fmt.aprintf("cannot read `%s`", path) }
			append(inout files, tar.File{path = fmt.aprintf("%s%s", top, path), data = data})
		case .Symlink: return fmt.aprintf("`%s` is a link, which cannot be published", path)
		case:          return fmt.aprintf("`%s` is not a file, and cannot be published", path)
		}
	}
	return ""
}

// A subpackage may be called `build` as well.
@(private)
has_sources :: proc(dir: string) -> bool {
	entries, _ := fs.read_directory(dir)
	for e in entries { if e.kind == .File && strings.has_suffix(e.name, ".odin") { return true } }
	return false
}

@(private)
is_built :: proc(name: string) -> bool { return name == "debug" || name == "release" || name == "package" }

// The body is what Cargo sends: the length of the metadata, the metadata, the length of the archive, the archive.
upload :: proc(registry: string, m: Manifest, a: Archive, token: string) -> String {
	api, failed := api_of(registry)
	if failed != "" { return failed }
	b := strings.builder_make()
	fmt.sbprintf(inout b, `{{"name":%s,"vers":%s,"description":%s,"license":%s,"cksum":%s,"deps":[`, json.quote(m.name), json.quote(m.version), json.quote(m.description), json.quote(m.license), json.quote(a.checksum))
	first := true
	seen: map[String]bool
	for d in a.dependencies {
		once := fmt.aprintf("%s %s %s", d.package_name, d.req, d.registry)
		if d.req == "" || seen[once] { continue } // a directory of the package
		seen[once] = true
		if !first { strings.write_byte(inout b, ',') }
		first = false
		fmt.sbprintf(inout b, `{{"name":%s,"req":%s,"registry":%s}}`, json.quote(d.package_name), json.quote(d.req), json.quote(d.registry) if d.registry != "" && d.registry != registry else String("null"))
	}
	strings.write_string(inout b, "]}")
	metadata := strings.finish(sink b)
	body: [dynamic]u8
	put_length(inout body, len(metadata))
	for i in 0..<len(metadata) { append(inout body, metadata[i]) }
	put_length(inout body, len(a.bytes))
	for x in a.bytes { append(inout body, x) }

	dir := registry_cache()
	if fs.make_directory_all(dir) != .None { return fmt.aprintf("cannot create `%s`", dir) }
	path := fmt.aprintf("%s/upload.tmp%d", dir, os.get_pid())
	options := fmt.aprintf("%s/options.tmp%d", dir, os.get_pid())
	fs.remove(options)
	defer fs.remove(path)
	defer fs.remove(options)
	if fs.write_entire_file(path, body[:]) != .None { return fmt.aprintf("cannot write `%s`", path) }
	extra: [dynamic]string
	append(inout extra, "--upload-file", path[:], "--header", "Content-Type: application/octet-stream", "--header", "Expect:")
	if token != "" {
		for i in 0..<len(token) { if token[i] <= ' ' || token[i] >= 0x7f || token[i] == '"' || token[i] == '\\' { return fmt.aprintf("%s has a character in it that is not allowed", TOKEN_VARIABLE) } }
		// Everybody on this machine can see the arguments of a program.
		if fs.write_private(options, fmt.aprintf("header = \"Authorization: %s\"\n", token)) != .None { return fmt.aprintf("cannot write `%s`", options) }
		append(inout extra, "--config", options[:])
	}
	// Redirects are not followed.
	text, status, unreached := ask(fmt.aprintf("%s/api/v1/packages/new", api), extra[:])
	if unreached != "" { return unreached }
	doc, ok := json.parse(text)
	if status != 200 && status != 201 || ok && json.member(doc, doc.root, "errors") != 0 { return complaint(api, status, text) }
	return ""
}

@(private)
put_length :: proc(inout to: [dynamic]u8, n: int) { for i in 0..<4 { append(inout to, u8(n>>uint(8*i)&0xff)) } }

// A directory with what is in the archive, for the caller to remove.
unpack_for_check :: proc(a: Archive) -> (dir: String, err: String) {
	files, refused := tar.read(a.bytes[:])
	if refused != "" { return "", refused }
	staging := fmt.aprintf("%s/check.tmp%d/%s", registry_cache(), os.get_pid(), a.name)
	fs.remove_all(staging)
	if !write_files(staging, files[:], len(a.name)+len(a.version)+2) { return "", fmt.aprintf("cannot write to `%s`", staging) }
	return staging, ""
}
