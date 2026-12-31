// Content-addressed store for compiler outputs, one entry per package subtree.
//
// The key covers the subtree's own sources, its children's keys, the flags and the target, but not
// where the subtree is mounted. Edges only point downward, so an edit changes the keys of the
// edited package and its ancestors and of nothing else.
package cache

import "std:fmt"
import "std:fs"
import "std:hash"
import "std:os"
import "std:strings"

Child :: struct {
	name: string,
	key:  string,
}

key :: proc(compiler, target, flags, source_hash: string, children: []Child) -> String {
	b: strings.Builder
	fmt.sbprintf(inout b, "safe-odin-1\ncompiler %s\ntarget %s\nflags %s\nsource %s\n", compiler, target, flags, source_hash)
	for c in children { fmt.sbprintf(inout b, "child %s %s\n", c.name, c.key) }
	return digest(strings.to_string(b))
}

digest :: proc(s: string) -> String { return hash.sha256(s) }

file_digest :: proc(path: string) -> String {
	text, err := fs.read_text(path)
	if err != .None { return String("unknown") }
	return digest(text)
}

// Entries end with their own digest; a truncated or corrupted one reads as a miss.
load :: proc(root, k, kind: string) -> (text: String, ok: bool) {
	data, err := fs.read_text(entry_path(root, k, kind))
	if err != .None || len(data) < 64 || digest(data[64:]) != data[:64] { return String{}, false }
	return String(data[64:]), true
}

store :: proc(root, k, kind, text: string) {
	path := entry_path(root, k, kind)
	if fs.make_directory_all(fmt.aprintf("%s/build", root)) != .None { return }
	tmp := fmt.aprintf("%s.tmp%d", path, os.get_pid())
	if fs.write_text(tmp, strings.concatenate({digest(text), text})) != .None { return }
	if fs.rename(tmp, path) != .None { fs.remove(tmp) }
}

@(private)
entry_path :: proc(root, k, kind: string) -> String {
	return fmt.aprintf("%s/build/%s.%s", root, k, kind)
}
