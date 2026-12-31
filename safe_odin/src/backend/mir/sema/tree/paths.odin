package tree

import "std:fs"
import "std:strings"

// Every path inside the compiler uses `/`; Windows accepts it everywhere we pass one.
normalize :: proc(path: string) -> String {
	s, _ := strings.replace_all(path, "\\", "/")
	return clean(s)
}

@(private)
join :: proc(dir, name: string) -> String { return clean(strings.concatenate({dir, "/", name})) }

// The shortest way to write `path`, going by its text alone.
@(private="file")
clean :: proc(path: string) -> String {
	rooted := strings.has_prefix(path, "/")
	kept: [dynamic]string
	for part in strings.split(path, "/") {
		switch part {
		case "", ".":
		case "..":
			if len(kept) > 0 && kept[len(kept)-1] != ".." { pop(inout kept) } else if !rooted { append(inout kept, part) }
		case: append(inout kept, part)
		}
	}
	if len(kept) == 0 { return "/" if rooted else "." }
	return strings.concatenate({"/" if rooted else "", strings.join(kept[:], "/")})
}

@(private)
is_absolute :: proc(path: string) -> bool {
	if strings.has_prefix(path, "/") || strings.has_prefix(path, "\\") { return true }
	return len(path) >= 2 && path[1] == ':' && ((path[0] | 0x20) >= 'a' && (path[0] | 0x20) <= 'z')
}

// Where `path` really leads, with every symlink resolved, so that containment checks are about the
// place and not about its name. A name with a `\` in it would be taken for something else.
@(private)
canonical :: proc(path: string) -> (result: String, ok: bool) {
	full, err := fs.absolute(path if path != "" else ".")
	if err != .None || strings.contains(full, "\\") { return "", false }
	return full, true
}

// Strict containment: `path` must be below `dir`, not equal to it.
@(private)
is_inside :: proc(path, dir: string) -> bool {
	if !strings.has_prefix(path, dir) { return false }
	return len(path) > len(dir)+1 && path[len(dir)] == '/' if !strings.has_suffix(dir, "/") else len(path) > len(dir)
}

@(private)
parent_dir :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	return path[:i] if i > 0 else "/"
}

@(private)
base_name :: proc(path: string) -> string { return path[strings.last_index_byte(path, '/')+1:] }
