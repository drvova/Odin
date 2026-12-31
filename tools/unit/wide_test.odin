package sema
import "core:math/rand"
import "core:testing"
import "core:fmt"
@(private="file") i :: proc(w: Wide) -> i128 { return i128(u128(w.hi)<<64 | u128(w.lo)) }
@(private="file") w :: proc(v: i128) -> Wide { return Wide{u64(u128(v)>>64), u64(u128(v) & 0xffff_ffff_ffff_ffff)} }
@(test)
wide_matches_i128 :: proc(t: ^testing.T) {
	some :: proc() -> i128 {
		v := i128(rand.uint128()) >> uint(rand.int_max(128))
		return v if rand.int_max(8) > 0 else i128(rand.int_max(5)-2)
	}
	for _ in 0..<20000 {
		a, b := some(), some()
		s := rand.int_max(127)
		testing.expect_value(t, i(w_add(w(a), w(b))), a+b)
		testing.expect_value(t, i(w_sub(w(a), w(b))), a-b)
		testing.expect_value(t, i(w_mul(w(a), w(b))), a*b)
		if b != 0 {
			q, r := w_div(w(a), w(b))
			testing.expect_value(t, i(q), a/b)
			testing.expect_value(t, i(r), a%b)
		}
		testing.expect_value(t, i(w_shl(w(a), s)), a << uint(s))
		testing.expect_value(t, i(w_shr(w(a), s)), a >> uint(s))
		testing.expect_value(t, w_cmp(w(a), w(b)), -1 if a < b else 1 if a > b else 0)
		testing.expect_value(t, i(w_or(w_and(w(a), w(b)), w_xor(w(a), w(b)))), a|b)
		testing.expect_value(t, w_text(w(a)), fmt.tprintf("%d", a))
		testing.expect_value(t, w_fits_int(w(a)), a >= i128(min(int)) && a <= i128(max(int)))
		if v, ok := w_parse(fmt.tprintf("0x%x", abs(a))); a != min(i128) && abs(a) < 1<<120 { testing.expect(t, ok && i(v) == abs(a)) }
		f := f64(a)
		testing.expect(t, abs(w_f64(w(a))-f) <= abs(f)*1e-15)
		if abs(f) < 1e38 { testing.expect_value(t, i(w_from_f64(f)), i128(f)) }
	}
}
