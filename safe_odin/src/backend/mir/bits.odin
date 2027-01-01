package mir

@(private) Bits :: [dynamic]u64

@(private)
make_bits :: proc(n: int, full := false) -> Bits {
	b := make(Bits, (n+63)/64)
	if full { for inout w in b { w = max(u64) } }
	return b
}
@(private) has   :: proc(b: Bits, i: int) -> bool { return b[i>>6]&(1<<uint(i&63)) != 0 }
@(private) set   :: proc(inout b: Bits, i: int) { b[i>>6] |= 1 << uint(i&63) }
@(private) flip  :: proc(inout b: Bits, i: int) { b[i>>6] ~= 1 << uint(i&63) }
@(private) unset :: proc(inout b: Bits, i: int) { b[i>>6] &~= 1 << uint(i&63) }

// The combining operations report whether `a` changed.
@(private)
unite :: proc(inout a: Bits, b: Bits) -> bool {
	changed := false
	for w, i in b {
		n := a[i] | w
		changed ||= n != a[i]
		a[i] = n
	}
	return changed
}

@(private)
is_same :: proc(a, b: Bits) -> bool {
	for w, i in a { if w != b[i] { return false } }
	return true
}

@(private)
intersect :: proc(inout a: Bits, b: Bits) -> bool {
	changed := false
	for w, i in b {
		n := a[i] & w
		changed ||= n != a[i]
		a[i] = n
	}
	return changed
}

// The first set bit at or after `from`, or -1.
@(private)
next_bit :: proc(b: Bits, from: int) -> int {
	for i := from >> 6; i < len(b); i += 1 {
		w := b[i]
		if i == from>>6 { w &= max(u64) << uint(from&63) }
		if w == 0 { continue }
		bit := i * 64
		for w&1 == 0 { w >>= 1; bit += 1 }
		return bit
	}
	return -1
}
