// Semantic versions (semver.org 2.0.0), and requirements on them as Cargo writes them.
package semver

import "std:strings"

Version :: struct {
	major, minor, patch: int,
	pre, build:          string,
}

parse :: proc(s: string) -> (v: Version, ok: bool) {
	p, count, read := parse_partial(s)
	return p, read && count == 3
}

// Below zero, zero or above zero. The build is not part of the order.
compare :: proc(a, b: Version) -> int {
	if a.major != b.major { return -1 if a.major < b.major else 1 }
	if a.minor != b.minor { return -1 if a.minor < b.minor else 1 }
	if a.patch != b.patch { return -1 if a.patch < b.patch else 1 }
	return compare_pre(a.pre, b.pre)
}

// `1.2.3`, but also `1.2`, `1`, `1.*` and `*`. `count` is how many numbers there are.
@(private)
parse_partial :: proc(s: string) -> (v: Version, count: int, ok: bool) {
	out: Version
	rest := s
	if plus := strings.index_byte(rest, '+'); plus >= 0 {
		out.build = rest[plus+1:]
		rest = rest[:plus]
		if !are_identifiers(out.build, false) { return out, 0, false }
	}
	if dash := strings.index_byte(rest, '-'); dash >= 0 {
		out.pre = rest[dash+1:]
		rest = rest[:dash]
		if !are_identifiers(out.pre, true) { return out, 0, false }
	}
	parts := strings.split(rest, ".")
	if len(parts) > 3 { return out, 0, false }
	n := 0
	for part, i in parts {
		if part == "*" {
			if i != len(parts)-1 || i == 2 && n != 2 { return out, 0, false }
			break
		}
		x, read := parse_number(part)
		if !read { return out, 0, false }
		switch i {
		case 0: out.major = x
		case 1: out.minor = x
		case:   out.patch = x
		}
		n += 1
	}
	return out, n, n == 3 || out.pre == "" && out.build == ""
}

@(private)
parse_number :: proc(s: string) -> (x: int, ok: bool) {
	if len(s) == 0 || len(s) > 15 || len(s) > 1 && s[0] == '0' { return 0, false }
	value := 0
	for i in 0..<len(s) {
		if s[i] < '0' || s[i] > '9' { return 0, false }
		value = value*10 + int(s[i]-'0')
	}
	return value, true
}

@(private)
is_number :: proc(s: string) -> bool {
	for i in 0..<len(s) { if s[i] < '0' || s[i] > '9' { return false } }
	return len(s) > 0
}

@(private)
are_identifiers :: proc(s: string, ordered: bool) -> bool {
	for part in strings.split(s, ".") {
		if part == "" || ordered && is_number(part) && len(part) > 1 && part[0] == '0' { return false }
		for i in 0..<len(part) {
			switch part[i] {
			case '0'..='9', 'a'..='z', 'A'..='Z', '-':
			case: return false
			}
		}
	}
	return true
}

@(private)
compare_pre :: proc(a, b: string) -> int {
	if a == b { return 0 }
	if a == "" { return 1 } // a release comes after what led to it
	if b == "" { return -1 }
	x, y := strings.split(a, "."), strings.split(b, ".")
	for i in 0..<min(len(x), len(y)) {
		if x[i] == y[i] { continue }
		p, q := is_number(x[i]), is_number(y[i])
		if p != q { return -1 if p else 1 }
		if p && len(x[i]) != len(y[i]) { return -1 if len(x[i]) < len(y[i]) else 1 }
		return -1 if x[i] < y[i] else 1
	}
	return -1 if len(x) < len(y) else 1
}

// One part of a requirement. `count` is how many numbers of the version were given.
@(private)
Comparator :: struct {
	op:      string,
	version: Version,
	count:   int,
}

@(private)
parse_comparator :: proc(text: string) -> (c: Comparator, ok: bool) {
	s := strings.trim_space(text)
	op := ""
	for x in ([]string{">=", "<=", ">", "<", "=", "^", "~"}) {
		if strings.has_prefix(s, x) {
			op = x
			s = strings.trim_space(s[len(x):])
			break
		}
	}
	v, count, read := parse_partial(s)
	if op == "" { op = "=" if strings.has_suffix(s, "*") else "^" }
	return Comparator{op, v, count}, read
}

@(private)
is_exactly :: proc(v: Version, c: Comparator) -> bool {
	w := c.version
	return (c.count < 1 || v.major == w.major) && (c.count < 2 || v.minor == w.minor) && (c.count < 3 || v.patch == w.patch) && (c.count == 0 || v.pre == w.pre)
}

// Whether `v` comes after, or before, everything that the comparator's version stands for.
@(private)
is_beyond :: proc(v: Version, c: Comparator, after: bool) -> bool {
	w := c.version
	if c.count < 1 { return false }
	if v.major != w.major { return (v.major > w.major) == after }
	if c.count < 2 { return false }
	if v.minor != w.minor { return (v.minor > w.minor) == after }
	if c.count < 3 { return false }
	if v.patch != w.patch { return (v.patch > w.patch) == after }
	order := compare_pre(v.pre, w.pre)
	return order > 0 if after else order < 0
}

@(private)
holds :: proc(v: Version, c: Comparator) -> bool {
	w := c.version
	if c.count == 0 { return true }
	switch c.op {
	case "=":  return is_exactly(v, c)
	case ">":  return is_beyond(v, c, true)
	case "<":  return is_beyond(v, c, false)
	case ">=": return is_exactly(v, c) || is_beyond(v, c, true)
	case "<=": return is_exactly(v, c) || is_beyond(v, c, false)
	case "~":
		if v.major != w.major || c.count > 1 && v.minor != w.minor { return false }
		if c.count > 2 && v.patch != w.patch { return v.patch > w.patch }
		return compare_pre(v.pre, w.pre) >= 0 || c.count < 3
	}
	// `^`: up to the next version that may break something, that of the first number that is not zero.
	if v.major != w.major { return false }
	if c.count < 2 { return true }
	if v.minor != w.minor { return w.major > 0 && v.minor > w.minor }
	if c.count < 3 { return true }
	if v.patch != w.patch { return (w.major > 0 || w.minor > 0) && v.patch > w.patch }
	return compare_pre(v.pre, w.pre) >= 0
}

is_requirement :: proc(req: string) -> bool {
	for text in strings.split(req, ",") { if _, ok := parse_comparator(text); !ok { return false } }
	return true
}

// Whether `v` meets every one of the requirements in `req`, which are separated by commas. A
// pre-release only does if one of them names a pre-release of the same version.
meets :: proc(v: Version, req: string) -> bool {
	named := v.pre == ""
	for text in strings.split(req, ",") {
		c, ok := parse_comparator(text)
		if !ok || !holds(v, c) { return false }
		w := c.version
		if w.pre != "" && w.major == v.major && w.minor == v.minor && w.patch == v.patch { named = true }
	}
	return named
}
