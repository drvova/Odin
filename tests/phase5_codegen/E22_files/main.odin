package main

import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// Everything happens in a directory next to the program.
main :: proc() {
	args := os.args()
	root := fs.join(fs.dir(args[0]), "files")
	assert(clean(root), "cannot remove what an earlier run left")
	fmt.println(fs.kind(root), fs.exists(root), fs.make_directory_all(fs.join(root, "a//b/c/")), fs.make_directory_all(root))
	fmt.println(fs.is_dir(root), fs.is_file(root), fs.make_directory(root), fs.make_directory(fs.join(root, "x/y")))

	file := fs.join(root, "a/text.txt")
	fmt.println(fs.write_text(file, "one\ntwo\n"), fs.is_file(file), fs.kind(file))
	text, err := fs.read_text(file)
	fmt.println(strings.split_lines(text), err)
	fmt.println(fs.write_entire_file(file, nil))
	nothing, no_error := fs.read_entire_file(file)
	fmt.println(nothing, no_error)

	big := make([dynamic]u8, 100_000)
	for inout x, i in big { x = u8(i % 251) }
	fmt.println(fs.write_entire_file(file, big[:]))
	back, _ := fs.read_entire_file(file)
	same := len(back) == len(big)
	for x, i in back { same = same && x == big[i] }
	fmt.println(len(back), same)

	fmt.println(fs.rename(file, fs.join(root, "a/moved")), fs.exists(file), fs.rename(file, file))
	for name in ([]string{"zeta", "alpha", "mid"}) { assert(fs.write_text(fs.join(root, name), name) == .None) }
	entries, list_err := fs.read_directory(root)
	for e in entries { fmt.println(e.name, e.kind) }
	fmt.println(list_err)
	fmt.println(fs.remove(fs.join(root, "a")), fs.remove(fs.join(root, "mid")), fs.remove(fs.join(root, "mid")))

	show_missing(fs.join(root, "none"))
	show_missing("")
	show_missing("a\x00b")
	show_missing(root)
	full, absolute_err := fs.absolute(fs.join(root, "a/../a/./b"))
	fmt.println(strings.has_suffix(full, "/files/a/b"), full[0] == '/' || full[1] == ':', absolute_err)
	full, absolute_err = fs.absolute(fs.join(root, "none"))
	fmt.println(full == "", absolute_err)
	fmt.println(fs.base("a/b.c"), fs.dir("a/b.c"), fs.dir("b"), fs.dir("/b"), fs.join("a/", "b"), fs.join("", "b"), fs.base("a/") == "")
	fmt.println(clean(root), fs.exists(root))
}

show_missing :: proc(path: string) {
	data, err := fs.read_entire_file(path)
	entries, list_err := fs.read_directory(fs.join(path, "none"))
	fmt.println(data, err, entries, list_err, fs.exists(path))
}

clean :: proc(path: string) -> bool {
	if fs.link_kind(path) == .Directory {
		entries, _ := fs.read_directory(path)
		for e in entries { if !clean(fs.join(path, e.name)) { return false } }
	}
	return fs.remove(path) == .None || !fs.exists(path)
}
