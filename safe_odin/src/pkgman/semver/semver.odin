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

// Everything from `low` up to, but without, `high`.
@(private)
Range :: struct {
	low, high: Version,
	open:      bool, // there is no `high`
	exact:     bool, // only `low`
}

@(private)
after :: proc(v: Version, part: int) -> Version {
	switch part {
	case 0: return Version{major = v.major + 1}
	case 1: return Version{major = v.major, minor = v.minor+1}
	}
	return Version{major = v.major, minor = v.minor, patch = v.patch+1}
}

@(private)
parse_range :: proc(text: string) -> (range: Range, ok: bool) {
	s := strings.trim_space(text)
	op := "^"
	for x in ([]string{">=", "<=", ">", "<", "=", "^", "~"}) {
		if strings.has_prefix(s, x) {
			op = x
			s = strings.trim_space(s[len(x):])
			break
		}
	}
	v, count, read := parse_partial(s)
	if !read { return {}, false }
	if count == 0 { return Range{open = true}, true }
	if strings.has_suffix(s, "*") && op == "^" { op = "=" }
	switch op {
	case "=":
		if count == 3 { return Range{low = v, exact = true}, true }
		return Range{low = v, high = after(v, count-1)}, true
	case "~":  return Range{low = v, high = after(v, min(count-1, 1))}, true
	case ">=": return Range{low = v, open = true}, true
	case ">":
		if count < 3 { return Range{low = after(v, count-1), open = true}, true }
		if v.pre != "" { return Range{low = Version{v.major, v.minor, v.patch, strings.leak(strings.concatenate({v.pre, ".0"})), ""}, open = true}, true }
		return Range{low = after(v, 2), open = true}, true
	case "<": return Range{high = v}, true
	case "<=":
		if count < 3 { return Range{high = after(v, count-1)}, true }
		if v.pre != "" { return Range{high = Version{v.major, v.minor, v.patch, strings.leak(strings.concatenate({v.pre, ".0"})), ""}}, true }
		return Range{high = after(v, 2)}, true
	}
	// Up to the next version that may break something: that of the first number that is not zero.
	part := 2
	if v.major > 0 || count == 1 { part = 0 } else if v.minor > 0 || count == 2 { part = 1 }
	return Range{low = v, high = after(v, part)}, true
}

is_requirement :: proc(req: string) -> bool {
	for text in strings.split(req, ",") { if _, ok := parse_range(text); !ok { return false } }
	return true
}

// Whether `v` meets every one of the requirements in `req`, which are separated by commas. A
// pre-release only does if one of them names a pre-release of the same version.
meets :: proc(v: Version, req: string) -> bool {
	named := v.pre == ""
	for text in strings.split(req, ",") {
		r, ok := parse_range(text)
		if !ok { return false }
		if r.exact {
			if compare(v, r.low) != 0 { return false }
		} else {
			if compare(v, r.low) < 0 || !r.open && compare(v, r.high) >= 0 { return false }
		}
		for x in ([]Version{r.low, r.high}) {
			if x.pre != "" && x.major == v.major && x.minor == v.minor && x.patch == v.patch { named = true }
		}
	}
	return named
}
