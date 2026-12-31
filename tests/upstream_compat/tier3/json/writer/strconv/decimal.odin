// Multiple precision decimal numbers for use by the `strconv` package.
//
// NOTE: This is only for floating point printing and parsing and nothing else.
package strconv

@(private)
Decimal :: struct {
	digits:        [800]u8, // big-endian digits
	count:         int,
	decimal_point: int,
	neg, trunc:    bool,
}

// Sets a Decimal from a given string `s`, which is a number as JSON has it.
@(private)
set :: proc(inout d: Decimal, s: string) {
	d = Decimal{}
	i := 0
	if s[i] == '-' {
		i += 1
		d.neg = true
	}

	// digits
	saw_dot := false
	nd := 0
	for ; i < len(s); i += 1 {
		if s[i] == '.' {
			saw_dot = true
			d.decimal_point = nd
			continue
		}
		if s[i] < '0' || s[i] > '9' {
			break
		}
		if s[i] == '0' && nd == 0 {
			d.decimal_point -= 1
			continue
		}
		nd += 1
		if d.count < len(d.digits) {
			d.digits[d.count] = s[i]
			d.count += 1
		} else if s[i] != '0' {
			d.trunc = true
		}
	}
	if !saw_dot {
		d.decimal_point = nd
	}

	if i < len(s) {
		i += 1 // the `e`
		exp_sign := 1
		switch s[i] {
		case '+': i += 1
		case '-':
			i += 1
			exp_sign = -1
		}
		e := 0
		for ; i < len(s); i += 1 {
			e = max(int) if e > (max(int)-9)/10 else e*10+int(s[i]-'0')
		}
		if exp_sign > 0 {
			d.decimal_point = max(int) if d.decimal_point > max(int)-e else d.decimal_point+e
		} else {
			d.decimal_point = min(int) if d.decimal_point < min(int)+e else d.decimal_point-e
		}
	}
}

// Trims trailing zeros in the given Decimal, updating the count and decimal_point values as needed.
@(private)
trim :: proc(inout a: Decimal) {
	for a.count > 0 && a.digits[a.count-1] == '0' {
		a.count -= 1
	}
	if a.count == 0 {
		a.decimal_point = 0
	}
}

// Converts a given u64 integer `idx` to its Decimal representation in the provided Decimal struct.
@(private)
assign :: proc(inout a: Decimal, idx: u64) {
	buf: [64]u8
	n := 0
	for i := idx; i > 0; i /= 10 {
		buf[n] = '0' + u8(i%10)
		n += 1
	}

	a.count = 0
	for n -= 1; n >= 0; n -= 1 {
		a.digits[a.count] = buf[n]
		a.count += 1
	}
	a.decimal_point = a.count
	trim(inout a)
}

// Shifts the Decimal value to the right by k positions.
@(private)
shift_right :: proc(inout a: Decimal, k: uint) {
	r := 0 // read index
	w := 0 // write index

	n: u64
	for ; n>>k == 0; r += 1 {
		if r >= a.count {
			if n == 0 {
				// Just in case
				a.count = 0
				return
			}
			for n>>k == 0 {
				n = n * 10
				r += 1
			}
			break
		}
		n = n*10 + u64(a.digits[r]-'0')
	}
	a.decimal_point -= r - 1

	mask := u64(1)<<k - 1

	for ; r < a.count; r += 1 {
		c := u64(a.digits[r])
		dig := n >> k
		n &= mask
		a.digits[w] = '0' + u8(dig)
		w += 1
		n = n*10 + c - '0'
	}

	for n > 0 {
		dig := n >> k
		n &= mask
		if w < len(a.digits) {
			a.digits[w] = '0' + u8(dig)
			w += 1
		} else if dig > 0 {
			a.trunc = true
		}
		n *= 10
	}

	a.count = w
	trim(inout a)
}

@(private)
Shift_Left_Offset :: struct { delta: int, cutoff: string }

@(private, rodata)
SHIFT_LEFT_OFFSETS := [61]Shift_Left_Offset{
	{0, ""},
	{1, "5"},
	{1, "25"},
	{1, "125"},
	{2, "625"},
	{2, "3125"},
	{2, "15625"},
	{3, "78125"},
	{3, "390625"},
	{3, "1953125"},
	{4, "9765625"},
	{4, "48828125"},
	{4, "244140625"},
	{4, "1220703125"},
	{5, "6103515625"},
	{5, "30517578125"},
	{5, "152587890625"},
	{6, "762939453125"},
	{6, "3814697265625"},
	{6, "19073486328125"},
	{7, "95367431640625"},
	{7, "476837158203125"},
	{7, "2384185791015625"},
	{7, "11920928955078125"},
	{8, "59604644775390625"},
	{8, "298023223876953125"},
	{8, "1490116119384765625"},
	{9, "7450580596923828125"},
	{9, "37252902984619140625"},
	{9, "186264514923095703125"},
	{10, "931322574615478515625"},
	{10, "4656612873077392578125"},
	{10, "23283064365386962890625"},
	{10, "116415321826934814453125"},
	{11, "582076609134674072265625"},
	{11, "2910383045673370361328125"},
	{11, "14551915228366851806640625"},
	{12, "72759576141834259033203125"},
	{12, "363797880709171295166015625"},
	{12, "1818989403545856475830078125"},
	{13, "9094947017729282379150390625"},
	{13, "45474735088646411895751953125"},
	{13, "227373675443232059478759765625"},
	{13, "1136868377216160297393798828125"},
	{14, "5684341886080801486968994140625"},
	{14, "28421709430404007434844970703125"},
	{14, "142108547152020037174224853515625"},
	{15, "710542735760100185871124267578125"},
	{15, "3552713678800500929355621337890625"},
	{15, "17763568394002504646778106689453125"},
	{16, "88817841970012523233890533447265625"},
	{16, "444089209850062616169452667236328125"},
	{16, "2220446049250313080847263336181640625"},
	{16, "11102230246251565404236316680908203125"},
	{17, "55511151231257827021181583404541015625"},
	{17, "277555756156289135105907917022705078125"},
	{17, "1387778780781445675529539585113525390625"},
	{18, "6938893903907228377647697925567626953125"},
	{18, "34694469519536141888238489627838134765625"},
	{18, "173472347597680709441192448139190673828125"},
	{19, "867361737988403547205962240695953369140625"},
}

@(private)
prefix_less :: proc(a: Decimal, s: string) -> bool {
	for i in 0..<len(s) {
		if i >= a.count {
			return true
		}
		if a.digits[i] != s[i] {
			return a.digits[i] < s[i]
		}
	}
	return false
}

// Shifts the decimal of the input value to the left by `k` places, less than 61.
@(private)
shift_left :: proc(inout a: Decimal, k: uint) {
	delta := SHIFT_LEFT_OFFSETS[k].delta
	if prefix_less(a, SHIFT_LEFT_OFFSETS[k].cutoff) {
		delta -= 1
	}

	read_index := a.count
	write_index := a.count + delta

	n: u64
	for read_index > 0 || n > 0 {
		if read_index > 0 {
			read_index -= 1
			n += u64(a.digits[read_index]-'0') << k
		}
		quo := n / 10
		rem := n - 10*quo
		write_index -= 1
		if write_index < len(a.digits) {
			a.digits[write_index] = '0' + u8(rem)
		} else if rem != 0 {
			a.trunc = true
		}
		n = quo
	}

	a.decimal_point += delta

	a.count = min(max(a.count+delta, 0), len(a.digits))
	trim(inout a)
}

// Shifts the decimal of the input value by the specified number of places, to the left if that is positive.
@(private)
shift :: proc(inout a: Decimal, i: int) {
	MAX_SHIFT :: 60

	k := i
	switch {
	case a.count == 0:
	// no need to update
	case k > 0:
		for k > MAX_SHIFT {
			shift_left(inout a, MAX_SHIFT)
			k -= MAX_SHIFT
		}
		shift_left(inout a, uint(k))
	case k < 0:
		for k < -MAX_SHIFT {
			shift_right(inout a, MAX_SHIFT)
			k += MAX_SHIFT
		}
		shift_right(inout a, uint(-k))
	}
}

// Determines if the Decimal can be rounded up at the given digit index
@(private)
can_round_up :: proc(a: Decimal, nd: int) -> bool {
	if nd < 0 || nd >= a.count {
		return false
	}
	if a.digits[nd] == '5' && nd+1 == a.count {
		if a.trunc {
			return true
		}
		return nd > 0 && (a.digits[nd-1]-'0')%2 != 0
	}

	return a.digits[nd] >= '5'
}

// Rounds the Decimal at the given digit index
@(private)
round :: proc(inout a: Decimal, nd: int) {
	if nd < 0 || nd >= a.count {
		return
	}
	if can_round_up(a, nd) {
		round_up(inout a, nd)
	} else {
		round_down(inout a, nd)
	}
}

@(private)
round_up :: proc(inout a: Decimal, nd: int) {
	if nd < 0 || nd >= a.count {
		return
	}

	for i := nd - 1; i >= 0; i -= 1 {
		if a.digits[i] < '9' {
			a.digits[i] += 1
			a.count = i + 1
			return
		}
	}

	// Number is just 9s
	a.digits[0] = '1'
	a.count = 1
	a.decimal_point += 1
}

@(private)
round_down :: proc(inout a: Decimal, nd: int) {
	if nd < 0 || nd >= a.count {
		return
	}
	a.count = nd
	trim(inout a)
}

// Extracts the rounded integer part of a decimal value. There are no guarantees about overflow.
@(private)
rounded_integer :: proc(a: Decimal) -> u64 {
	if a.decimal_point > 20 {
		return 0xffff_ffff_ffff_ffff
	}
	i := 0
	n: u64 = 0
	m := min(a.decimal_point, a.count)
	for ; i < m; i += 1 {
		n = n*10 + u64(a.digits[i]-'0')
	}
	for ; i < a.decimal_point; i += 1 {
		n *= 10
	}
	if can_round_up(a, a.decimal_point) {
		n += 1
	}
	return n
}
