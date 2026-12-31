// Content-addressed store for compiler outputs, one entry per package subtree.
//
// The key covers the subtree's own sources, its children's keys, the flags and the target, but not
// where the subtree is mounted. Edges only point downward, so an edit changes the keys of the
// edited package and its ancestors and of nothing else.
package cache

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:strings"

Child :: struct {
	name: string,
	key:  string,
}

key :: proc(compiler, target, flags, source_hash: string, children: []Child) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, "safe-odin-1\ncompiler %s\ntarget %s\nflags %s\nsource %s\n", compiler, target, flags, source_hash)
	for c in children { fmt.sbprintf(&b, "child %s %s\n", c.name, c.key) }
	return digest(strings.to_string(b))
}

digest :: proc(s: string) -> string {
	return string(hex.encode(hash.hash_string(.SHA256, s)))
}

file_digest :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil { return "unknown" }
	return digest(string(data))
}

// Entries end with their own digest; a truncated or corrupted one reads as a miss.
load :: proc(root, k, kind: string) -> (text: string, ok: bool) {
	data, err := os.read_entire_file(entry_path(root, k, kind), context.allocator)
	if err != nil || len(data) < 64 { return }
	text = string(data[64:])
	return text, digest(text) == string(data[:64])
}

store :: proc(root, k, kind, text: string) {
	path := entry_path(root, k, kind)
	if err := os.make_directory_all(fmt.aprintf("%s/build", root)); err != nil && err != .Exist { return }
	tmp := fmt.aprintf("%s.tmp%d", path, os.get_pid())
	if os.write_entire_file(tmp, strings.concatenate({digest(text), text})) != nil { return }
	if os.rename(tmp, path) != nil { os.remove(tmp) }
}

@(private)
entry_path :: proc(root, k, kind: string) -> string {
	return fmt.aprintf("%s/build/%s.%s", root, k, kind)
}
