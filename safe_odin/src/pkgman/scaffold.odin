package pkgman

import "core:fmt"
import "core:os"
import "core:strings"

scaffold :: proc(dir, name: string) -> (err: string) {
	if !is_valid_name(name) { return fmt.aprintf("`%s` is not a valid package name: use letters, digits and `_`, not starting with a digit", name) }
	if os.exists(fmt.aprintf("%s/%s", dir, MANIFEST)) { return fmt.aprintf("`%s` already contains an %s", dir, MANIFEST) }
	if e := os.make_directory_all(fmt.aprintf("%s/src", dir)); e != nil && e != .Exist { return fmt.aprintf("cannot create `%s/src`", dir) }
	Template :: struct { path, text: string }
	files := []Template{
		{MANIFEST, fmt.aprintf("[package]\nname = %s\nversion = \"0.1.0\"\n\n[dependencies]\n", quote(name))},
		{"src/main.odin", "package main\n\nimport \"std:fmt\"\n\nmain :: proc() {\n\tfmt.println(\"Hello, Safe Odin!\")\n}\n"},
		{".gitignore", "/build/\n"},
	}
	for f in files {
		path := fmt.aprintf("%s/%s", dir, f.path)
		if os.exists(path) { continue } // `init` keeps what is already there
		if os.write_entire_file(path, f.text) != nil { return fmt.aprintf("cannot write `%s`", path) }
	}
	return ""
}

// Splits `odin add`'s argument into a dependency: `./dir`, `owner/repo`, `host/owner/repo` or a URL,
// optionally followed by `@rev`.
parse_spec :: proc(spec: string) -> (dep: Dependency, err: string) {
	source := spec
	if at := strings.last_index_byte(spec, '@'); at > strings.last_index_byte(spec, '/') {
		source, dep.rev = spec[:at], spec[at+1:]
		if dep.rev == "" { return dep, "empty revision after `@`" }
	}
	trimmed := strings.trim_right(source, "/")
	base := strings.trim_suffix(trimmed[strings.last_index_any(trimmed, "/:")+1:], ".git")
	dep.name, _ = strings.replace_all(base, "-", "_")
	if !is_valid_name(dep.name) { return dep, fmt.aprintf("cannot derive a package name from `%s`; pass `--name <name>`", spec) }
	switch {
	case strings.has_prefix(source, "./"):
		if dep.rev != "" { return dep, "a path dependency cannot have a revision" }
		dep.path = source[2:]
	case strings.contains(source, "://"), strings.contains(source, "@"), strings.has_prefix(source, "/"):
		dep.git = source
	case strings.count(source, "/") == 1:
		dep.git = fmt.aprintf("https://github.com/%s", source)
	case strings.count(source, "/") >= 2:
		dep.git = fmt.aprintf("https://%s", source)
	case:
		return dep, fmt.aprintf("`%s` is not a package source; use `owner/repo`, a git URL or `./dir`", spec)
	}
	return dep, ""
}
