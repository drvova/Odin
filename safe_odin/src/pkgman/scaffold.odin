package pkgman

import "std:fmt"
import "std:fs"
import "std:strings"

// Returns what went wrong, "" if nothing did.
scaffold :: proc(dir, name: string) -> String {
	if !is_valid_name(name) { return fmt.aprintf("`%s` is not a valid package name: use letters, digits and `_`, not starting with a digit", name) }
	if fs.exists(fmt.aprintf("%s/%s", dir, MANIFEST)) { return fmt.aprintf("`%s` already contains an %s", dir, MANIFEST) }
	if fs.make_directory_all(fmt.aprintf("%s/src", dir)) != .None { return fmt.aprintf("cannot create `%s/src`", dir) }
	Template :: struct { path, text: string }
	manifest := fmt.aprintf("[package]\nname = %s\nversion = \"0.1.0\"\n\n[dependencies]\n", quote(name))
	files := [?]Template{
		{MANIFEST, manifest},
		{"src/main.odin", "package main\n\nimport \"std:fmt\"\n\nmain :: proc() {\n\tfmt.println(\"Hello, Safe Odin!\")\n}\n"},
		{".gitignore", "/build/\n"},
	}
	for f in files {
		path := fmt.aprintf("%s/%s", dir, f.path)
		if fs.exists(path) { continue } // `init` keeps what is already there
		if fs.write_text(path, f.text) != .None { return fmt.aprintf("cannot write `%s`", path) }
	}
	return String{}
}

// Splits `odin add`'s argument into a dependency: `./dir`, `owner/repo`, `host/owner/repo` or a URL,
// optionally followed by `@rev`.
parse_spec :: proc(spec: string) -> (dep: Dependency, err: String) {
	out: Dependency
	source := keep(spec)
	at := strings.last_index_byte(source, '@')
	if at > strings.last_index_byte(source, '/') {
		out.rev = source[at+1:]
		source = source[:at]
		if out.rev == "" { return out, String("empty revision after `@`") }
	}
	trimmed := strings.trim_right(source, "/")
	name, _ := strings.replace_all(strings.trim_suffix(trimmed[strings.last_index_any(trimmed, "/:")+1:], ".git"), "-", "_")
	out.name = strings.leak(sink name)
	switch {
	case strings.has_prefix(source, "./"):
		if out.rev != "" { return out, String("a path dependency cannot have a revision") }
		out.path = source[2:]
	case strings.contains(source, "://"), strings.contains(source, "@"), strings.has_prefix(source, "/"):
		out.git = source
	case strings.count(source, "/") == 1:
		out.git = strings.leak(fmt.aprintf("https://github.com/%s", source))
	case strings.count(source, "/") >= 2:
		out.git = strings.leak(fmt.aprintf("https://%s", source))
	case:
		return out, fmt.aprintf("`%s` is not a package source; use `owner/repo`, a git URL or `./dir`", spec)
	}
	// Last, since a name that is given makes up for it.
	if !is_valid_name(out.name) { return out, fmt.aprintf("cannot derive a package name from `%s`; pass `--name <name>`", spec) }
	return out, String{}
}
