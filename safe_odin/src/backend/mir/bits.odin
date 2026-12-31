package mir

import "core:math/bits"

Bits :: []u64

make_bits :: proc(n: int, full := false) -> Bits {
	b := make(Bits, (n+63)/64)
	if full { for &w in b { w = max(u64) } }
	return b
}
has   :: proc(b: Bits, i: int) -> bool { return b[i>>6] & (1 << uint(i&63)) != 0 }
set   :: proc(b: Bits, i: int) { b[i>>6] |= 1 << uint(i&63) }
unset :: proc(b: Bits, i: int) { b[i>>6] &~= 1 << uint(i&63) }

// The combining operations report whether `a` changed.
unite :: proc(a, b: Bits) -> (changed: bool) {
	for w, i in b {
		n := a[i] | w
		changed ||= n != a[i]
		a[i] = n
	}
	return
}
intersect :: proc(a, b: Bits) -> (changed: bool) {
	for w, i in b {
		n := a[i] & w
		changed ||= n != a[i]
		a[i] = n
	}
	return
}

// The first set bit at or after `from`, or -1.
next_bit :: proc(b: Bits, from: int) -> int {
	for i := from>>6; i < len(b); i += 1 {
		w := b[i]
		if i == from>>6 { w &= max(u64) << uint(from&63) }
		if w != 0 { return i*64 + int(bits.count_trailing_zeros(w)) }
	}
	return -1
}
