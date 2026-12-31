// Archives in the `ustar` format, with nothing in them but files. `write` makes the same bytes of the same
// files on every machine; `read` takes apart what somebody else made, and trusts none of it.
package tar

import "std:fmt"
import "std:strings"

File :: struct {
	path: String, // with `/`, relative
	data: [dynamic]u8,
}

@(private) BLOCK     :: 512
@(private) MAX_FILES :: 20000

// Why a file of this name could end up in another place than it seems to, or cannot exist everywhere. Else "".
bad_path :: proc(path: string) -> string {
	if path == "" { return "is empty" }
	if len(path) > 255 { return "is too long" }
	if path[0] == '/' { return "is an absolute path" }
	for i in 0..<len(path) {
		switch path[i] {
		case 0..=0x1f, 0x7f..=0xff, '\\', ':', '*', '?', '"', '<', '>', '|': return "has a character in it that is not allowed"
		}
	}
	// Which letters are the same without their accents or their case is not the same everywhere.
	for part in strings.split(path, "/") {
		if part == ".." { return "contains `..`" }
		if part == "" { return "has an empty part" }
		if part[0] == '.' { return "has a hidden part" }
		if part[len(part)-1] == '.' || part[len(part)-1] == ' ' || part[0] == ' ' { return "has a part that starts or ends with a space, or ends with a dot" }
		dot := strings.index_byte(part, '.')
		name := strings.to_lower(part[:dot] if dot >= 0 else part)
		switch name {
		case "con", "prn", "aux", "nul": return "is the name of a device on Windows"
		}
		if len(name) == 4 && (strings.has_prefix(name, "com") || strings.has_prefix(name, "lpt")) && name[3] >= '0' && name[3] <= '9' { return "is the name of a device on Windows" }
	}
	return ""
}

// Whether all the names can exist side by side, also where upper and lower case are the same.
@(private)
collision :: proc(files: []File) -> (path: String, found: bool) {
	names: map[String]bool         // of files, in lower case
	directories: map[String]String // how they are written, by the same
	for f in files {
		name := strings.to_lower(f.path)
		if names[name] { return clone(f.path), true }
		for i in 0..<len(name) {
			if name[i] != '/' { continue }
			if name[:i] in directories {
				if directories[name[:i]] != f.path[:i] { return clone(f.path), true }
			} else {
				directories[String(name[:i])] = String(f.path[:i])
			}
		}
		names[name] = true
	}
	for f in files { if strings.to_lower(f.path) in directories { return clone(f.path), true } }
	return "", false
}

@(private)
put :: proc(inout header: [512]u8, at: int, text: string) { for i in 0..<len(text) { header[at+i] = text[i] } }

// Octal digits, as many as fit in front of the zero at the end of the field.
@(private)
put_octal :: proc(inout header: [512]u8, at, size, value: int) {
	x := value
	for i := at + size - 2; i >= at; i -= 1 {
		header[i] = u8('0' + x%8)
		x /= 8
	}
}

@(private)
sum_of :: proc(header: [512]u8) -> int {
	sum := 0
	for x, i in header { sum += int(x) if i < 148 || i >= 156 else ' ' }
	return sum
}

// Where to split a path that does not fit into the 100 bytes of its field: at -1 there is no need to, at 0 no way.
@(private)
split_at :: proc(path: string) -> int {
	if len(path) <= 100 { return -1 }
	for i := min(len(path)-2, 155); i > 0; i -= 1 { if path[i] == '/' && len(path)-i-1 <= 100 { return i } }
	return 0
}

write :: proc(files: []File) -> (bytes: [dynamic]u8, err: String) {
	out: [dynamic]u8
	if name, found := collision(files); found { return out, fmt.aprintf("`%s` is there twice where upper and lower case are the same", name) }
	for f in files {
		if why := bad_path(f.path); why != "" { return out, fmt.aprintf("the path `%s` %s", f.path, why) }
		header: [512]u8
		at := split_at(f.path)
		if at == 0 { return out, fmt.aprintf("the path `%s` is too long", f.path) }
		put(inout header, 0, f.path[at+1:] if at > 0 else f.path[:])
		if at > 0 { put(inout header, 345, f.path[:at]) }
		put(inout header, 100, "0000644")
		put(inout header, 108, "0000000")
		put(inout header, 116, "0000000")
		put_octal(inout header, 124, 12, len(f.data))
		put_octal(inout header, 136, 12, 0) // no time: it would differ
		header[156] = '0'
		put(inout header, 257, "ustar")
		put(inout header, 263, "00")
		put_octal(inout header, 148, 7, sum_of(header))
		header[155] = ' '
		for x in header { append(inout out, x) }
		for x in f.data { append(inout out, x) }
		for len(out)%BLOCK != 0 { append(inout out, 0) }
	}
	for _ in 0..<2*BLOCK { append(inout out, 0) }
	return out, ""
}

// The text of a field, up to a zero byte. After that there may be nothing.
@(private)
field :: proc(bytes: []u8, at, size: int) -> (text: String, ok: bool) {
	b := strings.builder_make()
	ended := false
	for i in at..<at+size {
		if bytes[i] == 0 { ended = true } else if ended { return "", false } else { strings.write_byte(inout b, bytes[i]) }
	}
	return strings.finish(sink b), true
}

@(private)
octal :: proc(bytes: []u8, at, size: int) -> (value: int, ok: bool) {
	x, count := 0, 0
	i := at
	for i < at+size && bytes[i] == ' ' { i += 1 }
	for ; i < at+size && bytes[i] >= '0' && bytes[i] <= '7'; i += 1 {
		x = x*8 + int(bytes[i]-'0')
		count += 1
	}
	for ; i < at+size; i += 1 { if bytes[i] != 0 && bytes[i] != ' ' { return 0, false } }
	return x, count > 0
}

@(private)
is_zero :: proc(bytes: []u8) -> bool {
	for x in bytes { if x != 0 { return false } }
	return true
}

// All files, or why not a single one: nothing is to be written before everything was looked at.
read :: proc(bytes: []u8) -> (files: [dynamic]File, err: String) {
	out: [dynamic]File
	at := 0
	for {
		if at+BLOCK > len(bytes) { return nil, "the archive ends in the middle" }
		header := bytes[at:at+BLOCK]
		if is_zero(header) {
			if len(bytes)-at < 2*BLOCK || !is_zero(bytes[at:]) { return nil, "the archive does not end where it says" }
			break
		}
		at += BLOCK
		all: [512]u8
		for x, i in header { all[i] = x }
		sum, summed := octal(header, 148, 8)
		if !summed || sum != sum_of(all) { return nil, "a header of the archive is damaged" }
		magic, is_text := field(header, 257, 6)
		if !is_text || magic != "ustar" || header[263] != '0' || header[264] != '0' { return nil, "the archive is not in the `ustar` format" }
		name, name_ok := field(header, 0, 100)
		prefix, prefix_ok := field(header, 345, 155)
		if !name_ok || !prefix_ok { return nil, "a name in the archive goes on after its end" }
		path := strings.concatenate({prefix, "/", name}) if prefix != "" else clone(name)
		size, sized := octal(header, 124, 12)
		if !sized { return nil, fmt.aprintf("`%s` has no valid size", printable(path)) }
		why := ""
		switch header[156] {
		case '0', 0:
		case '1', '2': why = "is a link"
		case '5':
			if name != "" && size == 0 { path = String(strings.trim_suffix(path, "/")) } else { why = "is a directory with something in it" }
		case: why = "is not a file"
		}
		if why == "" { why = bad_path(path) }
		if why != "" { return nil, fmt.aprintf("the entry `%s` %s", printable(path), why) }
		if size > len(bytes)-at { return nil, "the archive ends in the middle" }
		if header[156] == '5' { continue } // comes with the files in it
		if len(out) >= MAX_FILES { return nil, fmt.aprintf("there are more than %d files in the archive", MAX_FILES) }
		f := File{path = path}
		for x in bytes[at:at+size] { append(inout f.data, x) }
		append(inout out, sink f)
		at += (size + BLOCK - 1) / BLOCK * BLOCK
	}
	if name, found := collision(out[:]); found { return nil, fmt.aprintf("the entry `%s` is there twice, or differs from another only in upper and lower case, or is a file and a directory", name) }
	return out, ""
}

// Text from elsewhere, for a message: on one line, and not too long.
printable :: proc(s: string) -> String {
	cut := s[:min(len(s), 300)]
	for len(cut) < len(s) && len(cut) > 0 && s[len(cut)]&0xc0 == 0x80 { cut = cut[:len(cut)-1] }
	lines, _ := strings.replace_all(strings.printable(cut), "\n", " ")
	out, _ := strings.replace_all(lines, "\t", " ")
	return out
}
