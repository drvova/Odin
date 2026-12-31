package tree

import "core:os"
import "core:path/slashpath"
import "core:strings"

// Every path inside the compiler uses `/`; Windows accepts it everywhere we pass one.
normalize :: proc(path: string) -> string {
	s, _ := strings.replace_all(path, "\\", "/")
	return slashpath.clean(s)
}

join :: proc(elems: ..string) -> string {
	return slashpath.clean(strings.join(elems, "/"))
}

is_absolute :: proc(path: string) -> bool {
	if strings.has_prefix(path, "/") || strings.has_prefix(path, "\\") {
		return true
	}
	return len(path) >= 2 && path[1] == ':' && ((path[0] | 0x20) >= 'a' && (path[0] | 0x20) <= 'z')
}

// Resolves every symlink in `path` by walking it one component at a time, so containment checks see
// where a path really leads. Written against `core:os` only, so it behaves the same on every OS.
canonical :: proc(path: string) -> (result: string, ok: bool) {
	abs, err := os.get_absolute_path(path, context.allocator)
	if err != nil {
		return "", false
	}
	pending: [dynamic]string // stack of components still to visit, last first
	push_all :: proc(stack: ^[dynamic]string, p: string) {
		parts := strings.split(p, "/")
		#reverse for part in parts {
			if part != "" && part != "." {
				append(stack, part)
			}
		}
	}
	root :: proc(p: string) -> (prefix, rest: string) {
		if len(p) >= 2 && p[1] == ':' {
			return p[:2], p[2:]
		}
		return "", p
	}
	prefix, rest := root(normalize(abs))
	push_all(&pending, rest)
	current := prefix
	links := 0
	for len(pending) > 0 {
		part := pop(&pending)
		if part == ".." {
			current = current[:max(len(prefix), strings.last_index_byte(current, '/'))]
			continue
		}
		next := strings.concatenate({current, "/", part})
		info, stat_err := os.lstat(next, context.allocator)
		if stat_err != nil {
			return "", false
		}
		if info.type == .Symlink {
			links += 1
			if links > 64 {
				return "", false
			}
			target, link_err := os.read_link(next, context.allocator)
			if link_err != nil {
				return "", false
			}
			target = normalize(target)
			if is_absolute(target) {
				prefix, target = root(target)
				current = prefix
			}
			push_all(&pending, target)
			continue
		}
		current = next
	}
	return current if current != prefix else strings.concatenate({prefix, "/"}), true
}

// Strict containment: `path` must be below `dir`, not equal to it.
is_inside :: proc(path, dir: string) -> bool {
	d := dir if strings.has_suffix(dir, "/") else strings.concatenate({dir, "/"})
	return len(path) > len(d) && strings.has_prefix(path, d)
}

parent_dir :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	return path[:i] if i > 0 else "/"
}

base_name :: proc(path: string) -> string {
	return path[strings.last_index_byte(path, '/')+1:]
}
