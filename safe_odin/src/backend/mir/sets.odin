package mir

// Sets of loans. Many places hold the same few sets at the same time, so each distinct one is stored once,
// and is known by its number. Zero is the empty set.
//
// The member i is the loan i in the near half, n+i the same loan in the far half; see `Loan`.
@(private)
Sets :: struct {
	n:      int, // loans
	all:    [dynamic][dynamic]int, // sorted
	after:  [dynamic]int,          // another set with the same hash, or 0
	first:  map[u64]int,           // by hash
	unions: map[[2]int]int,
	halves: map[[2]int]int,
}

@(private) NEAR     :: 0 // the near half as it is
@(private) FAR      :: 1 // the far half as it is
@(private) NEAR_FAR :: 2 // the near half as a far one
@(private) FAR_NEAR :: 3 // the far half as a near one

@(private)
make_sets :: proc(loans: int) -> Sets {
	s := Sets{n = loans}
	append(inout s.all, [dynamic]int{})
	append(inout s.after, 0)
	return s
}

// The number of the set with these members, which are sorted and all different.
@(private)
intern :: proc(inout s: Sets, sink members: [dynamic]int) -> int {
	if len(members) == 0 { return 0 }
	hash := u64(14695981039346656037)
	for x in members { hash = (hash ~ u64(x)) * 1099511628211 }
	first, found := s.first[hash]
	if found {
		next: for at := first; at != 0; at = s.after[at] {
			if len(s.all[at]) != len(members) { continue }
			for x, i in members { if s.all[at][i] != x { continue next } }
			return at
		}
	}
	id := len(s.all)
	append(inout s.all, sink members)
	append(inout s.after, first if found else 0)
	s.first[hash] = id
	return id
}

@(private)
merge :: proc(a, b: []int) -> [dynamic]int {
	out := make([dynamic]int, 0, len(a)+len(b))
	i, j := 0, 0
	for i < len(a) || j < len(b) {
		if j == len(b) || i < len(a) && a[i] < b[j] { append(inout out, a[i]); i += 1; continue }
		if i < len(a) && a[i] == b[j] { i += 1 }
		append(inout out, b[j])
		j += 1
	}
	return out
}

@(private)
union_of :: proc(inout s: Sets, a, b: int) -> int {
	if a == b || b == 0 { return a }
	if a == 0 { return b }
	key := [2]int{min(a, b), max(a, b)}
	if known, ok := s.unions[key]; ok { return known }
	id := intern(inout s, merge(s.all[a][:], s.all[b][:]))
	s.unions[key] = id
	return id
}

// One half of a set; which one, and as what, is one of the constants above.
@(private)
half_of :: proc(inout s: Sets, a, which: int) -> int {
	if a == 0 { return 0 }
	key := [2]int{a, which}
	if known, ok := s.halves[key]; ok { return known }
	out: [dynamic]int
	from_far := which == FAR || which == FAR_NEAR
	for x in s.all[a] {
		if (x >= s.n) != from_far { continue }
		append(inout out, x+s.n if which == NEAR_FAR else x-s.n if which == FAR_NEAR else x)
	}
	id := intern(inout s, sink out)
	s.halves[key] = id
	return id
}

// Both halves of these loans, which are sorted.
@(private)
both_halves :: proc(inout s: Sets, loans: []int) -> int {
	out := make([dynamic]int, 0, 2*len(loans))
	for x in loans { append(inout out, x) }
	for x in loans { append(inout out, s.n+x) }
	return intern(inout s, sink out)
}

// The set without these loans, which are sorted.
@(private)
without :: proc(inout s: Sets, a: int, loans: []int) -> int {
	some := false
	for x in loans { if holds(s, a, x) { some = true; break } }
	if !some { return a }
	out: [dynamic]int
	for x in s.all[a] { if !contains(loans, x%s.n) { append(inout out, x) } }
	return intern(inout s, sink out)
}

// Where the first member that is not less than `x` is, or would be.
@(private)
lower_bound :: proc(list: []int, x: int) -> int {
	lo, hi := 0, len(list)
	for lo < hi {
		middle := lo + (hi-lo)/2
		if list[middle] < x { lo = middle + 1 } else { hi = middle }
	}
	return lo
}

@(private)
contains :: proc(list: []int, x: int) -> bool {
	at := lower_bound(list, x)
	return at < len(list) && list[at] == x
}

// Whether the loan is in either half.
@(private)
holds :: proc(s: Sets, a, loan: int) -> bool { return a != 0 && (contains(s.all[a][:], loan) || contains(s.all[a][:], s.n+loan)) }

// What each slot holds; those that are not listed hold nothing. Sorted by slot.
@(private)
Holding :: struct { slot, set: u32 }
@(private)
Held :: [dynamic]Holding

@(private)
place_in :: proc(h: Held, slot: int) -> int {
	lo, hi := 0, len(h)
	for lo < hi {
		middle := lo + (hi-lo)/2
		if int(h[middle].slot) < slot { lo = middle + 1 } else { hi = middle }
	}
	return lo
}

@(private)
held_by :: proc(h: Held, slot: int) -> int {
	at := place_in(h, slot)
	return int(h[at].set) if at < len(h) && int(h[at].slot) == slot else 0
}

@(private)
hold_set :: proc(inout h: Held, slot, set: int) {
	at := place_in(h, slot)
	there := at < len(h) && int(h[at].slot) == slot
	if there && set != 0 { h[at].set = u32(set); return }
	if there {
		for i in at..<len(h)-1 { h[i] = h[i+1] }
		pop(inout h)
		return
	}
	if set == 0 { return }
	append(inout h, Holding{})
	for i := len(h) - 1; i > at; i -= 1 { h[i] = h[i-1] }
	h[at] = Holding{u32(slot), u32(set)}
}

// Adds to `into` what the slots of `wanted` hold in `from`. Reports whether that is anything new.
@(private)
join_held :: proc(inout s: Sets, inout into: Held, from: Held, wanted: Bits) -> bool {
	out: Held
	changed := false
	i := 0
	for h in from {
		if !has(wanted, int(h.slot)) { continue }
		for i < len(into) && into[i].slot < h.slot { append(inout out, into[i]); i += 1 }
		if i < len(into) && into[i].slot == h.slot {
			set := union_of(inout s, int(into[i].set), int(h.set))
			changed ||= set != int(into[i].set)
			append(inout out, Holding{h.slot, u32(set)})
			i += 1
			continue
		}
		append(inout out, h)
		changed = true
	}
	if !changed { return false }
	for i < len(into) { append(inout out, into[i]); i += 1 }
	into = out
	return true
}
