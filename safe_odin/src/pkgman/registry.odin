package pkgman

import "json"
import "semver"
import "std:fmt"
import "std:fs"
import "std:hash"
import "std:os"
import "std:strings"
import "tar"

// A sparse registry, laid out as Cargo's are: files below one URL, of which only those are read that are needed.
//   config.json          { "dl": where archives are, "api": where to search and publish }
//   <shard>/<name>       one line of JSON for each version of a package
// `~/.odin/cache/registry/` keeps what was read:
//   index/<sha256 of the URL>/    index files, and the ETag they came with
//   archives/<sha256>.tar         archives whose checksum was right
REGISTRY_VARIABLE :: "ODIN_REGISTRY"
TOKEN_VARIABLE    :: "ODIN_REGISTRY_TOKEN"

@(private) MAX_INDEX   :: 32 << 20
@(private) MAX_ARCHIVE :: 64 << 20

// One version of a package.
@(private)
Release :: struct {
	text:     string,
	version:  semver.Version,
	checksum: string,
	yanked:   bool,
}

// `https`, or `http` to this very machine: checksums come from the index, so nobody on the way may change it.
@(private)
bad_url :: proc(url: string) -> string {
	rest := ""
	switch {
	case strings.has_prefix(url, "https://"): rest = url[len("https://"):]
	case strings.has_prefix(url, "http://"):
		rest = url[len("http://"):]
		if !is_loopback(url) { return "`http` is only for a registry on this machine; use `https`" }
	case: return "it has to start with `https://`"
	}
	for i in 0..<len(url) {
		switch url[i] {
		case 0..=0x20, 0x7f..=0xff, '"', '\\', '<', '>', '^', '`', '{', '|', '}', '#': return "it has a character in it that is not allowed"
		}
	}
	end := strings.index_any(rest, "/?")
	host := rest[:end] if end >= 0 else rest
	if host == "" { return "it names no host" }
	if strings.contains(host, "@") { return "it may not contain a user name or a password" }
	return ""
}

@(private)
is_loopback :: proc(url: string) -> bool {
	if !strings.has_prefix(url, "http://") { return false }
	rest := url[len("http://"):]
	end := strings.index_any(rest, "/?")
	host := rest[:end] if end >= 0 else rest
	if strings.has_prefix(host, "[::1]") { return host == "[::1]" || host[5] == ':' }
	if colon := strings.index_byte(host, ':'); colon >= 0 { host = host[:colon] }
	return host == "localhost" || host == "127.0.0.1"
}

// The one way to write a registry's URL.
registry_url :: proc(url: string) -> (clean: string, err: String) {
	s := strings.trim_right(strings.trim_prefix(url, "sparse+"), "/")
	why := bad_url(s)
	if why == "" && strings.contains(s, "?") { why = "it may not contain a `?`" }
	if why != "" { return "", fmt.aprintf("`%s` cannot be a registry: %s", tar.printable(url), why) }
	return strings.leak(String(s)), ""
}

// Names in a registry are lowercase, so that no two of them look alike or share a file.
is_registry_name :: proc(s: string) -> bool {
	if !is_valid_name(s) || len(s) > 64 { return false }
	for i in 0..<len(s) { if s[i] >= 'A' && s[i] <= 'Z' { return false } }
	return true
}

@(private)
shard :: proc(name: string) -> String {
	switch len(name) {
	case 1: return fmt.aprintf("1/%s", name)
	case 2: return fmt.aprintf("2/%s", name)
	case 3: return fmt.aprintf("3/%s/%s", name[:1], name)
	}
	return fmt.aprintf("%s/%s/%s", name[:2], name[2:4], name)
}

// Has `curl` do it, which speaks TLS and knows the certificates and proxies of this machine. The body of the
// answer goes to the file `to`. A status of 0 means that there was no answer.
@(private)
request :: proc(url, to: string, limit: int, extra: []string) -> (status: int, err: String) {
	if why := bad_url(url); why != "" { return 0, fmt.aprintf("`%s` cannot be used: %s", tar.printable(url), why) }
	size := fmt.aprintf("%d", limit)
	command: [dynamic]string
	// `-q` comes first: no `.curlrc`, which could turn off that certificates are checked.
	append(inout command, "curl", "-q", "--silent", "--show-error", "--globoff", "--proto", "=http,https" if is_loopback(url) else "=https")
	append(inout command, "--proto-redir", "=https", "--max-redirs", "5", "--connect-timeout", "30", "--max-time", "600", "--max-filesize", size[:])
	append(inout command, "--user-agent", "safe-odin", "--output", to, "--write-out", "%{http_code}")
	// Else a proxy would see the token, and could answer in the place of this machine.
	if is_loopback(url) { append(inout command, "--noproxy", "*") }
	for x in extra { append(inout command, x) }
	append(inout command, "--url", url)
	result, failed := os.run_split(command[:])
	if failed != .None { return 0, "could not run `curl`; is it installed?" }
	if result.code != 0 {
		said := tar.printable(strings.trim_space(result.errors))
		return 0, fmt.aprintf("cannot reach `%s`: %s", url, said if said != "" else "curl failed")
	}
	code, read := strings.parse_int(strings.trim_space(result.out))
	if !read { return 0, fmt.aprintf("cannot make sense of the answer of `%s`", url) }
	return int(code), ""
}

@(private)
registry_cache :: proc() -> String { return fmt.aprintf("%s/registry", cache_root()) }

// A file of the index. The copy in the cache is used if the server says that it is still the same one.
@(private)
index_file :: proc(registry, path, saved: string) -> (text: String, found: bool, err: String) {
	dir := fmt.aprintf("%s/index/%s", registry_cache(), hash.sha256(registry))
	if fs.make_directory_all(dir) != .None { return "", false, fmt.aprintf("cannot create `%s`", dir) }
	kept := fmt.aprintf("%s/%s", dir, saved)
	tag := fmt.aprintf("%s.etag", kept)
	staged := fmt.aprintf("%s.tmp%d", kept, os.get_pid())
	staged_tag := fmt.aprintf("%s.tag", staged)
	defer fs.remove(staged)
	defer fs.remove(staged_tag)
	extra: [dynamic]string
	append(inout extra, "--location", "--etag-save", staged_tag[:])
	if fs.exists(kept) && fs.exists(tag) { append(inout extra, "--etag-compare", tag[:]) }
	status, failed := request(fmt.aprintf("%s/%s", registry, path), staged, MAX_INDEX, extra[:])
	if failed != "" { return "", false, failed }
	switch status {
	case 200:
		// The tag goes first and comes last, so it never stands next to a file that it does not belong to.
		fs.remove(tag)
		if fs.rename(staged, kept) != .None {
			// An answer without a body leaves no file.
			if fs.exists(staged) || fs.write_text(kept, "") != .None { return "", false, fmt.aprintf("cannot write to `%s`", dir) }
		}
		if fs.exists(staged_tag) { fs.rename(staged_tag, tag) }
	case 304:
	case 404, 410, 451:
		fs.remove(tag)
		fs.remove(kept)
		return "", false, ""
	case: return "", false, fmt.aprintf("`%s` answered with status %d", registry, status)
	}
	content, unread := fs.read_text(kept)
	if unread != .None || len(content) > MAX_INDEX { return "", false, fmt.aprintf("cannot read `%s`", kept) }
	return content, true, ""
}

@(private)
Endpoints :: struct { dl, api: string }

@(private)
endpoints :: proc(registry: string) -> (e: Endpoints, err: String) {
	text, found, failed := index_file(registry, "config.json", "config")
	if failed != "" { return {}, failed }
	if !found { return {}, fmt.aprintf("there is no registry at `%s`: it has no `config.json`", registry) }
	doc, ok := json.parse(text)
	dl, given := json.member_text(doc, doc.root, "dl")
	if !ok || !given { return {}, fmt.aprintf("the `config.json` of `%s` is not valid", registry) }
	if json.kind(doc, json.member(doc, doc.root, "auth-required")) == .True { return {}, fmt.aprintf("`%s` wants a login for reading, which is not supported", registry) }
	api, _ := json.member_text(doc, doc.root, "api")
	return Endpoints{strings.leak(String(dl)), strings.leak(String(strings.trim_right(api, "/")))}, ""
}

@(private)
api_of :: proc(registry: string) -> (api: string, err: String) {
	e, failed := endpoints(registry)
	if failed != "" { return "", failed }
	if e.api == "" { return "", fmt.aprintf("`%s` can be neither searched nor published to: its `config.json` names no `api`", registry) }
	return e.api, ""
}

// Every version of a package, and nothing that is in doubt.
@(private)
releases :: proc(registry, name: string) -> (list: [dynamic]Release, err: String) {
	if !is_registry_name(name) { return nil, fmt.aprintf("`%s` cannot be the name of a package in a registry: use lowercase letters, digits and `_`, at most 64 of them", tar.printable(name)) }
	text, found, failed := index_file(registry, shard(name), fmt.aprintf("p_%s", name))
	if failed != "" { return nil, failed }
	if !found { return nil, fmt.aprintf("there is no package `%s` in `%s`", name, registry) }
	out: [dynamic]Release
	seen: map[String]bool
	for line, i in strings.split_lines(text) {
		if strings.trim_space(line) == "" { continue }
		invalid :: proc(registry, name: string, line: int, why: string) -> String {
			return fmt.aprintf("line %d about `%s` in the index of `%s` %s", line+1, name, registry, why)
		}
		doc, ok := json.parse(line)
		if !ok { return nil, invalid(registry, name, i, "is not valid JSON") }
		if called, given := json.member_text(doc, doc.root, "name"); !given || called != name { return nil, invalid(registry, name, i, "is about another package") }
		vers, _ := json.member_text(doc, doc.root, "vers")
		cksum, _ := json.member_text(doc, doc.root, "cksum")
		if !is_hex(cksum) || len(cksum) != 64 { return nil, invalid(registry, name, i, "has no valid checksum") }
		yanked := json.kind(doc, json.member(doc, doc.root, "yanked"))
		if yanked != .True && yanked != .False { return nil, invalid(registry, name, i, "does not say whether the version was yanked") }
		r := Release{text = strings.leak(String(vers)), checksum = strings.leak(String(cksum)), yanked = yanked == .True}
		v, valid := semver.parse(r.text)
		if !valid { return nil, invalid(registry, name, i, "has no valid version") }
		r.version = v
		key := fmt.aprintf("%d.%d.%d-%s", v.major, v.minor, v.patch, v.pre)
		if seen[key] { return nil, invalid(registry, name, i, "repeats a version") }
		seen[key] = true
		append(inout out, r)
	}
	return out, ""
}

// The newest version that meets `req` and was not yanked. An empty `req` prefers releases, but takes a pre-release if there is nothing else.
@(private)
choose :: proc(registry, name, req: string) -> (best: Release, err: String) {
	list, failed := releases(registry, name)
	if failed != "" { return {}, failed }
	out: Release
	yanked, found := false, false
	for pre in ([]bool{false, true}) {
		if found || pre && req != "" { break }
		for r in list {
			if req != "" ? !semver.meets(r.version, req) : (r.version.pre != "") != pre { continue }
			if r.yanked {
				yanked = true
			} else if !found || semver.compare(r.version, out.version) > 0 {
				out, found = r, true
			}
		}
	}
	if found { return out, "" }
	if yanked { return {}, fmt.aprintf("every version of `%s` that meets `%s` was yanked from `%s`", name, req if req != "" else "*", registry) }
	return {}, fmt.aprintf("no version of `%s` in `%s` meets `%s`", name, registry, req if req != "" else "*")
}

newest_version :: proc(registry, name: string) -> (version: string, err: String) {
	r, failed := choose(registry, name, "")
	return r.text, failed
}

@(private)
download_url :: proc(dl: string, e: Locked) -> String {
	known := false
	out := String(dl)
	version, _ := strings.replace_all(e.version, "+", "%2B")
	path := shard(e.name)
	for marker in ([][2]string{{"{name}", e.name}, {"{crate}", e.name}, {"{version}", version}, {"{sha256-checksum}", e.checksum},
		{"{prefix}", path[:len(path)-len(e.name)-1]}, {"{lowerprefix}", path[:len(path)-len(e.name)-1]}}) {
		text, changed := strings.replace_all(out, marker[0], marker[1])
		known ||= changed
		out = text
	}
	return out if known else fmt.aprintf("%s/%s/%s/download", strings.trim_right(dl, "/"), e.name, version)
}

// The bytes of an archive, whose checksum is right.
@(private)
archive_of :: proc(e: Locked) -> (bytes: [dynamic]u8, err: String) {
	dir := fmt.aprintf("%s/archives", registry_cache())
	path := fmt.aprintf("%s/%s.tar", dir, e.checksum)
	if old, unread := fs.read_entire_file(path); unread == .None && hash_bytes(old[:]) == e.checksum { return old, "" }
	if fs.make_directory_all(dir) != .None { return nil, fmt.aprintf("cannot create `%s`", dir) }
	where_, failed := endpoints(e.registry)
	if failed != "" { return nil, failed }
	staged := fmt.aprintf("%s.tmp%d", path, os.get_pid())
	defer fs.remove(staged)
	url := download_url(where_.dl, e)
	status, unreached := request(url, staged, MAX_ARCHIVE, {"--location"})
	if unreached != "" { return nil, unreached }
	if status != 200 { return nil, fmt.aprintf("`%s` answered with status %d", url, status) }
	data, unread := fs.read_entire_file(staged)
	if unread != .None || len(data) > MAX_ARCHIVE { return nil, fmt.aprintf("cannot read what `%s` answered", url) }
	sum := hash_bytes(data[:])
	if sum != e.checksum {
		return nil, fmt.aprintf("checksum mismatch for `%s` %s: it should be %s, but `%s` sent %s", e.name, e.version, e.checksum, e.registry, sum)
	}
	if fs.rename(staged, path) != .None && !fs.exists(path) { return nil, fmt.aprintf("cannot write to `%s`", dir) }
	return data, ""
}

@(private)
hash_bytes :: proc(bytes: []u8) -> String {
	h := hash.sha256_start()
	hash.sha256_bytes(inout h, bytes)
	return hash.sha256_hex(h)
}

// Puts the package that `e` names into the content store. What its archive contains depends on nothing but the
// checksum, but what it is allowed to be used as does, so the store remembers that too.
@(private)
unpack :: proc(e: Locked) -> (sum: String, err: String) {
	bytes, failed := archive_of(e)
	if failed != "" { return "", failed }
	files, refused := tar.read(bytes[:])
	if refused != "" { return "", fmt.aprintf("the archive of `%s` %s is refused: %s", e.name, e.version, refused) }
	top := fmt.aprintf("%s-%s/", e.name, e.version)
	for f in files {
		if !strings.has_prefix(f.path, top) { return "", fmt.aprintf("the archive of `%s` %s is refused: the entry `%s` is not in `%s`", e.name, e.version, tar.printable(f.path), top) }
	}
	store := fmt.aprintf("%s/pkg", cache_root())
	staging := fmt.aprintf("%s/tmp-%s-%d", store, e.checksum, os.get_pid())
	fs.remove_all(staging)
	defer fs.remove_all(staging)
	if !write_files(staging, files[:], len(top)) { return "", fmt.aprintf("cannot write to `%s`", store) }
	// The index says one thing about what this is, the package itself may say another.
	m, problems := load_manifest(staging, MANIFEST)
	if !m.found || len(problems) > 0 { return "", fmt.aprintf("the archive of `%s` %s has no valid %s", e.name, e.version, MANIFEST) }
	if m.name != e.name || m.version != e.version {
		return "", fmt.aprintf("the archive of `%s` %s contains `%s` %s", e.name, e.version, tar.printable(m.name), tar.printable(m.version))
	}
	tree, ok := hash_tree(staging)
	if !ok { return "", "cannot hash the unpacked sources" }
	final := fmt.aprintf("%s/%s", store, tree)
	if !fs.exists(final) && fs.rename(staging, final) != .None && !fs.exists(final) { return "", fmt.aprintf("cannot create `%s`", final) }
	if !remember_origin(ARCHIVE, archive_key(e), tree) { return "", fmt.aprintf("cannot write to `%s`", cache_root()) }
	return tree, ""
}

@(private) ARCHIVE :: "archive" // no URL, so no repository's

@(private)
archive_key :: proc(e: Locked) -> String { return fmt.aprintf("%s %s %s", e.checksum, e.name, e.version) }

// `skip` bytes at the start of each path are left out. The paths were looked at when the archive was read.
@(private)
write_files :: proc(dir: string, files: []tar.File, skip: int) -> bool {
	if fs.make_directory_all(dir) != .None { return false }
	for f in files {
		path := fmt.aprintf("%s/%s", dir, f.path[skip:])
		if fs.make_directory_all(fs.dir(path)) != .None { return false }
		if fs.write_entire_file(path, f.data[:]) != .None { return false }
	}
	return true
}

@(private)
fetch_registry :: proc(want: Locked) -> (locked: Locked, err: String) {
	best, failed := choose(want.registry, want.name, want.rev)
	if failed != "" { return {}, failed }
	out := want
	out.version, out.checksum = best.text, best.checksum
	sum, refused := unpack(out)
	if refused != "" { return {}, refused }
	out.sha256 = strings.leak(sink sum)
	return out, ""
}

Found :: struct { name, version, description: String }

search :: proc(registry, query: string) -> (list: [dynamic]Found, total: int, err: String) {
	api, failed := api_of(registry)
	if failed != "" { return nil, 0, failed }
	escaped := strings.builder_make()
	digits := "0123456789ABCDEF"
	for i in 0..<len(query) {
		switch query[i] {
		case 'a'..='z', 'A'..='Z', '0'..='9', '_', '-', '.': strings.write_byte(inout escaped, query[i])
		case:
			strings.write_byte(inout escaped, '%')
			strings.write_byte(inout escaped, digits[int(query[i]>>4)])
			strings.write_byte(inout escaped, digits[int(query[i]&15)])
		}
	}
	text, status, unreached := ask(fmt.aprintf("%s/api/v1/packages?q=%s&per_page=50", api, strings.finish(sink escaped)), {"--location"})
	if unreached != "" { return nil, 0, unreached }
	if status != 200 { return nil, 0, complaint(api, status, text) }
	doc, ok := json.parse(text)
	packages := json.member(doc, doc.root, "packages")
	if !ok || json.kind(doc, packages) != .Array { return nil, 0, fmt.aprintf("cannot make sense of the answer of `%s`", api) }
	out: [dynamic]Found
	for p := json.first(doc, packages); p != 0; p = json.next(doc, p) {
		name, _ := json.member_text(doc, p, "name")
		version, _ := json.member_text(doc, p, "max_version")
		description, _ := json.member_text(doc, p, "description")
		if !is_registry_name(name) { continue }
		if _, valid := semver.parse(version); !valid { continue } // nothing left that was not yanked
		append(inout out, Found{String(name), String(version), tar.printable(description)})
	}
	count, counted := strings.parse_int(json.text(doc, json.member(doc, json.member(doc, doc.root, "meta"), "total")))
	shown := len(out)
	return out, max(count, shown) if counted else shown, ""
}

// The answer to a request, as text.
@(private)
ask :: proc(url: string, extra: []string) -> (text: String, status: int, err: String) {
	dir := registry_cache()
	if fs.make_directory_all(dir) != .None { return "", 0, fmt.aprintf("cannot create `%s`", dir) }
	answer := fmt.aprintf("%s/answer.tmp%d", dir, os.get_pid())
	fs.remove(answer)
	defer fs.remove(answer)
	code, failed := request(url, answer, MAX_INDEX, extra)
	if failed != "" { return "", 0, failed }
	said, unread := fs.read_text(answer)
	return said if unread == .None else String(""), code, ""
}

// What a registry says went wrong: `{"errors": [{"detail": "..."}]}`.
@(private)
complaint :: proc(api: string, status: int, text: string) -> String {
	doc, ok := json.parse(text)
	if ok {
		detail, given := json.member_text(doc, json.first(doc, json.member(doc, doc.root, "errors")), "detail")
		if given { return fmt.aprintf("`%s` answered: %s", api, tar.printable(detail)) }
	}
	return fmt.aprintf("`%s` answered with status %d", api, status)
}
