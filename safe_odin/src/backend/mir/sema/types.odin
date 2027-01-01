// Type checker for Safe Odin: AST in, typed HIR out. Packages are checked bottom-up; a package can
// only see its children, so sibling subtrees never influence each other.
package sema

import "std:fmt"
import "std:strings"

Type_Kind :: enum {
	Invalid, Void, Bool, Int, Float, Rune, String, Cstring, Rawptr,
	Untyped_Int, Untyped_Float, Untyped_Rune, Untyped_Nil, Untyped_Zero,
	Pointer, Multi_Pointer, Array, Slice, Dynamic, Map, Struct, Enum, Union, Proc, Thread, Tuple,
	Ref, // borrow; exists only in MIR
}

Field :: struct {
	name: string,
	type: Type_Id,
	span: Span,
}

Enum_Member :: struct {
	name:  string,
	value: Wide,
}

Param :: struct {
	name:    string,
	type:    Type_Id,
	mode:    Mode,
	default: Node_Id,
	span:    Span,
}

// An index into `Types.all`. Types are interned by `cname`, so equal ids are equal types. Zero is
// "no type", which is not the same as `T_INVALID`, the type of what was wrong.
Type_Id :: distinct u32

Type :: struct {
	kind:     Type_Kind,
	name:     string, // for diagnostics
	cname:    string,
	bits:     int,
	signed:   bool,
	elem:     Type_Id, // Map: of its values
	key:      Type_Id, // Map
	text:     bool,    // Dynamic: `String`, the owned text
	count:    int,
	fields:   List, // Struct, Tuple: of `Types.fields`
	variants: List, // Union: of `Types.lists`
	no_nil:   bool,
	members:  List,      // Enum: of `Types.members`
	params:   List,      // Proc: of `Types.params`
	result:   Type_Id,   // Proc; Void, a type or a Tuple
	entity:   Entity_Id, // the declaration of a named type
	args:     List,      // of a parametric struct; of `Types.lists`
	mut:      bool,      // Ref

	pending: bool, // its fields or variants are still being resolved

	drop_known, drop_result:     bool,
	borrow_known, borrow_result: bool,
}

// Every type in use. Holds nothing but names that live until the program ends, so text taken from
// here is no borrow of it.
Types :: struct {
	all:      [dynamic]Type,
	fields:   [dynamic]Field,
	members:  [dynamic]Enum_Member,
	params:   [dynamic]Param,
	lists:    [dynamic]Type_Id,
	by_cname: map[string]Type_Id,
	universe: map[string]Type_Id, // the predeclared ones by the name they are declared under
	c_types:  map[string]Type_Id, // members of `std:c`
}

// The universe, in the order in which `make_types` adds it.
T_NONE, T_INVALID, T_VOID, T_BOOL, T_INT, T_UINT, T_U8, T_I32, T_I64, T_F32 :: Type_Id(0), Type_Id(1), Type_Id(2), Type_Id(3), Type_Id(4), Type_Id(5), Type_Id(6), Type_Id(7), Type_Id(8), Type_Id(9)
T_F64, T_RUNE, T_STRING, T_CSTRING, T_RAWPTR :: Type_Id(10), Type_Id(11), Type_Id(12), Type_Id(13), Type_Id(14)
T_UNTYPED_INT, T_UNTYPED_FLOAT, T_UNTYPED_RUNE, T_UNTYPED_NIL, T_UNTYPED_ZERO :: Type_Id(15), Type_Id(16), Type_Id(17), Type_Id(18), Type_Id(19)
T_THREAD, T_OWNED, T_OS, T_ARCH :: Type_Id(20), Type_Id(21), Type_Id(22), Type_Id(23)

field_of   :: proc(t: Types, id: Type_Id, i: int) -> Field { return t.fields[int(t.all[id].fields.first)+i] }
variant_of :: proc(t: Types, id: Type_Id, i: int) -> Type_Id { return t.lists[int(t.all[id].variants.first)+i] }
member_of  :: proc(t: Types, id: Type_Id, i: int) -> Enum_Member { return t.members[int(t.all[id].members.first)+i] }
param_of   :: proc(t: Types, id: Type_Id, i: int) -> Param { return t.params[int(t.all[id].params.first)+i] }
// The predeclared types. Their ids are constants, which have to say the same as the order here.
@(private)
make_types :: proc() -> Types {
	t: Types
	basic :: proc(inout t: Types, id: Type_Id, kind: Type_Kind, name: string, bits := 0, signed := false) {
		assert(int(id) == len(t.all), "the universe is out of order")
		append(inout t.all, Type{kind = kind, name = name, cname = name, bits = bits, signed = signed})
		t.by_cname[name] = id
	}
	declared :: proc(inout t: Types, name: string, bits: int, signed: bool) -> Type_Id {
		id := Type_Id(len(t.all))
		basic(inout t, id, .Int, name, bits, signed)
		t.universe[name] = id
		return id
	}
	append(inout t.all, Type{})
	basic(inout t, T_INVALID, .Invalid, "<invalid>")
	basic(inout t, T_VOID, .Void, "void")
	basic(inout t, T_BOOL, .Bool, "bool")
	basic(inout t, T_INT, .Int, "int", 64, true)
	basic(inout t, T_UINT, .Int, "uint", 64, false)
	basic(inout t, T_U8, .Int, "u8", 8, false)
	basic(inout t, T_I32, .Int, "i32", 32, true)
	basic(inout t, T_I64, .Int, "i64", 64, true)
	basic(inout t, T_F32, .Float, "f32", 32)
	basic(inout t, T_F64, .Float, "f64", 64)
	basic(inout t, T_RUNE, .Rune, "rune", 32, true)
	basic(inout t, T_STRING, .String, "string")
	basic(inout t, T_CSTRING, .Cstring, "cstring")
	basic(inout t, T_RAWPTR, .Rawptr, "rawptr")
	basic(inout t, T_UNTYPED_INT, .Untyped_Int, "untyped integer")
	basic(inout t, T_UNTYPED_FLOAT, .Untyped_Float, "untyped float")
	basic(inout t, T_UNTYPED_RUNE, .Untyped_Rune, "untyped rune")
	basic(inout t, T_UNTYPED_NIL, .Untyped_Nil, "untyped nil")
	basic(inout t, T_UNTYPED_ZERO, .Untyped_Zero, "untyped {}")
	basic(inout t, T_THREAD, .Thread, "Thread")
	basic(inout t, T_OWNED, .Dynamic, "String")
	t.all[T_OWNED].elem = T_U8
	t.all[T_OWNED].text = true
	t.all[T_OWNED].cname = "odin_owned_string"
	basic(inout t, T_OS, .Enum, "Odin_OS_Type", 64, true)
	basic(inout t, T_ARCH, .Enum, "Odin_Arch_Type", 64, true)
	oses := []string{"Unknown", "Windows", "Darwin", "Linux", "Essence", "FreeBSD", "OpenBSD", "NetBSD", "Haiku", "WASI", "JS", "Orca", "Freestanding"}
	arches := []string{"Unknown", "amd64", "arm64", "i386", "arm32", "wasm32", "wasm64p32", "riscv64"}
	t.all[T_OS].members = List{0, u32(len(oses))}
	for n, i in oses { append(inout t.members, Enum_Member{n, wide(i)}) }
	t.all[T_ARCH].members = List{u32(len(oses)), u32(len(arches))}
	for n, i in arches { append(inout t.members, Enum_Member{n, wide(i)}) }

	for id in ([]Type_Id{T_BOOL, T_INT, T_UINT, T_U8, T_I32, T_I64, T_F32, T_F64, T_RUNE, T_STRING, T_OWNED, T_CSTRING, T_RAWPTR}) { t.universe[t.all[id].name] = id }
	t.universe["byte"] = T_U8
	i8 := declared(inout t, "i8", 8, true)
	i16 := declared(inout t, "i16", 16, true)
	u16 := declared(inout t, "u16", 16, false)
	u32_type := declared(inout t, "u32", 32, false)
	u64_type := declared(inout t, "u64", 64, false)
	declared(inout t, "uintptr", 64, false)

	t.c_types["int"], t.c_types["uint"] = T_I32, u32_type
	t.c_types["short"], t.c_types["ushort"] = i16, u16
	t.c_types["longlong"], t.c_types["ulonglong"] = T_I64, u64_type
	t.c_types["size_t"], t.c_types["ssize_t"] = T_UINT, T_INT
	t.c_types["long"] = T_I32 if ODIN_OS == .Windows else T_I64
	t.c_types["ulong"] = u32_type if ODIN_OS == .Windows else u64_type
	t.c_types["schar"], t.c_types["uchar"] = i8, T_U8
	t.c_types["float"], t.c_types["double"], t.c_types["bool"] = T_F32, T_F64, T_BOOL
	for id in 1..<len(t.all) { settle(inout t, Type_Id(id)) }
	return t
}

// Whether a type is owned or borrowed is asked for all the time, so it is noted once it is certain.
@(private)
settle :: proc(inout t: Types, id: Type_Id) {
	if is_settled(t.all[id]) || contains(t, id, .Pending) { return }
	drops, borrows := contains(t, id, .Owned), contains(t, id, .Borrow)
	t.all[id].drop_known, t.all[id].drop_result = true, drops
	t.all[id].borrow_known, t.all[id].borrow_result = true, borrows
}

// Whether nothing that it consists of is pending, nor ever will be again.
@(private="file")
is_settled :: proc(t: Type) -> bool { return t.drop_known && t.borrow_known }

@(private)
intern :: proc(inout c: Checker, t: Type) -> Type_Id {
	if old, ok := c.types.by_cname[t.cname]; ok { return old }
	id := Type_Id(len(c.types.all))
	append(inout c.types.all, t)
	c.types.by_cname[t.cname] = id
	return id
}

// Types made of others, which are complete as soon as these are.
@(private)
compose :: proc(inout c: Checker, t: Type) -> Type_Id {
	id := intern(inout c, t)
	settle(inout c.types, id)
	return id
}

pointer_to :: proc(inout c: Checker, elem: Type_Id) -> Type_Id {
	return compose(inout c, Type{kind = .Pointer, name = shown(fmt.aprintf("^%s", c.types.all[elem].name)), cname = bracket(c, "odin_ptr", {elem}), elem = elem})
}
multi_pointer_to :: proc(inout c: Checker, elem: Type_Id) -> Type_Id {
	return compose(inout c, Type{kind = .Multi_Pointer, name = shown(fmt.aprintf("[^]%s", c.types.all[elem].name)), cname = bracket(c, "odin_mptr", {elem}), elem = elem})
}
slice_of :: proc(inout c: Checker, elem: Type_Id) -> Type_Id {
	return compose(inout c, Type{kind = .Slice, name = shown(fmt.aprintf("[]%s", c.types.all[elem].name)), cname = bracket(c, "odin_slice", {elem}), elem = elem})
}
dynamic_of :: proc(inout c: Checker, elem: Type_Id) -> Type_Id {
	return compose(inout c, Type{kind = .Dynamic, name = shown(fmt.aprintf("[dynamic]%s", c.types.all[elem].name)), cname = bracket(c, "odin_dyn", {elem}), elem = elem})
}
map_of :: proc(inout c: Checker, key, elem: Type_Id) -> Type_Id {
	return compose(inout c, Type{kind = .Map, name = shown(fmt.aprintf("map[%s]%s", c.types.all[key].name, c.types.all[elem].name)), cname = bracket(c, "odin_map", {key, elem}), key = key, elem = elem})
}
array_of :: proc(inout c: Checker, elem: Type_Id, count: int) -> Type_Id {
	head := strings.leak(fmt.aprintf("odin_arr%d", count))
	cname := bracket(c, head, {elem})
	return compose(inout c, Type{kind = .Array, name = shown(fmt.aprintf("[%d]%s", count, c.types.all[elem].name)), cname = cname, elem = elem, count = count})
}
ref_to :: proc(inout c: Checker, elem: Type_Id, mut: bool) -> Type_Id {
	return compose(inout c, Type{kind = .Ref, name = shown(fmt.aprintf("%s %s", "inout" if mut else "in", c.types.all[elem].name)), cname = bracket(c, "odin_mut" if mut else "odin_ref", {elem}), elem = elem, mut = mut})
}
tuple_of :: proc(inout c: Checker, types: []Type_Id) -> Type_Id {
	cname := bracket(c, "odin_tuple", types)
	if old, ok := c.types.by_cname[cname]; ok { return old }
	parts: [dynamic]string
	first := u32(len(c.types.fields))
	for t, i in types {
		append(inout c.types.fields, Field{name = strings.leak(fmt.aprintf("%d", i)), type = t})
		append(inout parts, c.types.all[t].name)
	}
	return compose(inout c, Type{kind = .Tuple, name = shown(fmt.aprintf("(%s)", strings.join(parts[:], ", "))), cname = cname, fields = List{first, u32(len(types))}})
}
proc_type :: proc(inout c: Checker, params: []Param, result: Type_Id) -> Type_Id {
	b, cname: strings.Builder
	strings.write_string(inout b, "proc(")
	strings.write_string(inout cname, "odin_proc__of")
	for p, i in params {
		if i > 0 { strings.write_string(inout b, ", ") }
		type := c.types.all[p.type]
		switch p.mode {
		case .None, .In: fmt.sbprintf(inout cname, "__%s__and", type.cname)
		case .Inout:     strings.write_string(inout b, "inout "); fmt.sbprintf(inout cname, "__inout__%s__and", type.cname)
		case .Sink:      strings.write_string(inout b, "sink "); fmt.sbprintf(inout cname, "__sink__%s__and", type.cname)
		}
		strings.write_string(inout b, type.name)
	}
	strings.write_string(inout b, ")")
	if result != T_VOID { fmt.sbprintf(inout b, " -> %s", c.types.all[result].name) }
	fmt.sbprintf(inout cname, "__ret__%s__end", c.types.all[result].cname)
	symbol := shorten(strings.finish(sink cname))
	if old, ok := c.types.by_cname[symbol]; ok { return old }
	first := u32(len(c.types.params))
	for p in params { append(inout c.types.params, p) }
	return compose(inout c, Type{kind = .Proc, name = shown(strings.finish(sink b)), cname = symbol, params = List{first, u32(len(params))}, result = result})
}

is_integer :: proc(c: Checker, t: Type_Id) -> bool { return kind_of(c, t) == .Int || t == T_UNTYPED_INT }
is_untyped :: proc(t: Type_Id) -> bool { return t >= T_UNTYPED_INT && t <= T_UNTYPED_ZERO }
is_numeric :: proc(c: Checker, t: Type_Id) -> bool {
	#partial switch kind_of(c, t) {
	case .Int, .Float, .Rune, .Untyped_Int, .Untyped_Float, .Untyped_Rune: return true
	}
	return false
}
is_raw :: proc(c: Checker, t: Type_Id) -> bool { return is_raw_kind(kind_of(c, t)) }

@(private="file")
is_raw_kind :: proc(k: Type_Kind) -> bool {
	#partial switch k {
	case .Pointer, .Multi_Pointer, .Rawptr, .Cstring: return true
	}
	return false
}

// Why a type has no counterpart in C, or "". Structs are laid out as C does it, so one made of
// fitting fields fits.
foreign_mismatch :: proc(c: Checker, t: Type_Id) -> String {
	visited: [dynamic]Type_Id
	return mismatch_with_c(c, t, inout visited)
}

@(private="file")
mismatch_with_c :: proc(c: Checker, id: Type_Id, inout visited: [dynamic]Type_Id) -> String {
	for v in visited { if v == id { return "" } }
	append(inout visited, id)
	t := c.types.all[id]
	#partial switch t.kind {
	case .String:          return "use a `cstring`, or a pointer and a length"
	case .Map:             return "the table is laid out by this compiler only"
	case .Slice, .Dynamic: return "pass `raw_data(x)` and `len(x)`"
	case .Union:           return "a tagged union is laid out by this compiler only"
	case .Thread:          return "a thread belongs to this program's runtime"
	case .Tuple:           return "C returns a single value"
	case .Array:
		if t.count == 0 { return "C has no empty arrays" }
		return mismatch_with_c(c, t.elem, inout visited)
	case .Struct:
		if t.fields.count == 0 && !t.pending { return "C has no empty structs" }
		for i in 0..<int(t.fields.count) {
			f := field_of(c.types, id, i)
			why := mismatch_with_c(c, f.type, inout visited)
			if len(why) > 0 { return fmt.aprintf("field `%s`: %s", f.name, why) }
		}
	case .Proc:
		for i in 0..<int(t.params.count) {
			p := param_of(c.types, id, i)
			if !is_scalar(c, p.type) { return "callbacks take structs by pointer" }
			why := mismatch_with_c(c, p.type, inout visited)
			if len(why) > 0 { return why }
		}
		if t.result != T_VOID && !is_scalar(c, t.result) { return "callbacks return structs through a pointer" }
		if t.result != T_VOID { return mismatch_with_c(c, t.result, inout visited) }
	}
	return ""
}

has_raw     :: proc(c: Checker, t: Type_Id) -> bool { return contains(c.types, t, .Raw) }
has_cstring :: proc(c: Checker, t: Type_Id) -> bool { return contains(c.types, t, .Cstring) }

// Passed in registers: an `in` parameter of such a type is a copy, not a pointer to the caller's place.
is_scalar :: proc(c: Checker, t: Type_Id) -> bool {
	#partial switch kind_of(c, t) {
	case .Array, .Dynamic, .Map, .Struct, .Union, .Thread, .Tuple: return false
	}
	return true
}

// What to look for among the parts of a type.
@(private)
Trait :: enum { Raw, Cstring, Pending, Owned, Borrow, Slice_Or_Ref, Thread }

@(private="file")
has_trait :: proc(t: Type, trait: Trait) -> bool {
	switch trait {
	case .Raw:          return is_raw_kind(t.kind)
	case .Cstring:      return t.kind == .Cstring
	case .Pending:      return t.pending
	case .Owned:        return t.kind == .Dynamic || t.kind == .Map || t.kind == .Thread
	case .Borrow:       return t.kind == .Slice || t.kind == .String || t.kind == .Ref
	case .Slice_Or_Ref: return t.kind == .Slice || t.kind == .Ref
	case .Thread:       return t.kind == .Thread
	}
	return false
}

// Whether any component of `t`, seen through owned storage, has the trait.
@(private)
contains :: proc(types: Types, t: Type_Id, trait: Trait) -> bool {
	visited: [dynamic]Type_Id
	return any_component(types, t, trait, inout visited)
}

// The visited list makes this a least fixpoint for types that contain themselves through a dynamic array.
@(private="file")
any_component :: proc(types: Types, id: Type_Id, trait: Trait, inout visited: [dynamic]Type_Id) -> bool {
	t := types.all[id]
	if has_trait(t, trait) { return true }
	if is_settled(t) {
		#partial switch trait {
		case .Pending: return false
		case .Owned:   return t.drop_result
		case .Borrow:  return t.borrow_result
		}
	}
	for v in visited { if v == id { return false } }
	append(inout visited, id)
	#partial switch t.kind {
	case .Array, .Dynamic: return any_component(types, t.elem, trait, inout visited)
	case .Map:             return any_component(types, t.key, trait, inout visited) || any_component(types, t.elem, trait, inout visited)
	case .Struct, .Tuple:
		for i in 0..<int(t.fields.count) { if any_component(types, field_of(types, id, i).type, trait, inout visited) { return true } }
	case .Union:
		for i in 0..<int(t.variants.count) { if any_component(types, variant_of(types, id, i), trait, inout visited) { return true } }
	}
	return false
}

// Whether what `t` consists of is not fully known yet, because a declaration is in the middle of being resolved.
is_pending :: proc(c: Checker, t: Type_Id) -> bool { return contains(c.types, t, .Pending) }

// Whether a value of type `holder` could contain a slice of memory that belongs to a `target`.
can_point_into :: proc(c: Checker, holder, target: Type_Id) -> bool {
	held, stored, seen, seen_stored: [dynamic]Type_Id
	elements(c.types, holder, true, inout held, inout seen)
	elements(c.types, target, false, inout stored, inout seen_stored)
	for h in held { for x in stored { if h == x { return true } } }
	return false
}

// The same for the memory of a slice of `elem`s, whoever owns it.
can_point_among :: proc(c: Checker, holder, elem: Type_Id) -> bool {
	held, seen: [dynamic]Type_Id
	elements(c.types, holder, true, inout held, inout seen)
	for h in held { if h == elem { return true } }
	return can_point_into(c, holder, elem)
}

// The element types of either the slices in `id` or the arrays it owns.
@(private="file")
elements :: proc(types: Types, id: Type_Id, slices: bool, inout out: [dynamic]Type_Id, inout visited: [dynamic]Type_Id) {
	for v in visited { if v == id { return } }
	append(inout visited, id)
	t := types.all[id]
	#partial switch t.kind {
	case .Array, .Dynamic:
		if !slices { append(inout out, t.elem) }
		elements(types, t.elem, slices, inout out, inout visited)
	case .Map:
		if !slices { append(inout out, t.key, t.elem) }
		elements(types, t.key, slices, inout out, inout visited)
		elements(types, t.elem, slices, inout out, inout visited)
	case .String: if slices { append(inout out, T_U8) }
	case .Slice:
		if slices { append(inout out, t.elem); elements(types, t.elem, slices, inout out, inout visited) }
	case .Struct, .Tuple: for i in 0..<int(t.fields.count) { elements(types, field_of(types, id, i).type, slices, inout out, inout visited) }
	case .Union:          for i in 0..<int(t.variants.count) { elements(types, variant_of(types, id, i), slices, inout out, inout visited) }
	}
}

// Owned values: they have exactly one owner and are dropped when it goes out of scope.
needs_drop :: proc(c: Checker, t: Type_Id) -> bool {
	return c.types.all[t].drop_result if c.types.all[t].drop_known else contains(c.types, t, .Owned)
}

// Values that can hold a borrow, and so must not outlive what they were made from.
has_borrow :: proc(c: Checker, t: Type_Id) -> bool {
	return c.types.all[t].borrow_result if c.types.all[t].borrow_known else contains(c.types, t, .Borrow)
}

// `Send`: may move to another thread. Borrows would escape their owner's thread; raw pointers carry no guarantee.
is_send :: proc(c: Checker, t: Type_Id) -> bool { return !contains(c.types, t, .Borrow) && !contains(c.types, t, .Raw) }

// What a global may not hold: memory that is dropped, or a borrow. The text of a constant is neither.
is_unfit_for_global :: proc(c: Checker, t: Type_Id) -> bool { return needs_drop(c, t) || contains(c.types, t, .Slice_Or_Ref) }

// Whether equal values of `t` can be told by looking at them, as a key of a `map` needs it.
is_key :: proc(c: Checker, t: Type_Id) -> bool {
	fitting: [dynamic]Type_Id
	return fits_key(c, t, inout fitting)
}

// `fitting` has the types that were met before: one that holds two of the next, and so on, is a tree of them.
@(private="file")
fits_key :: proc(c: Checker, id: Type_Id, inout fitting: [dynamic]Type_Id) -> bool {
	for f in fitting { if f == id { return true } }
	t := c.types.all[id]
	#partial switch t.kind {
	case .Bool, .Int, .Rune, .Enum, .String, .Pointer, .Multi_Pointer, .Rawptr: return true
	case .Dynamic: return t.text
	case .Array:   return fits_key(c, t.elem, inout fitting)
	case .Struct:
		for i in 0..<int(t.fields.count) { if !fits_key(c, field_of(c.types, id, i).type, inout fitting) { return false } }
		append(inout fitting, id)
		return true
	}
	return false
}

// Whether `t` contains `target`, which is not settled yet, by value, which would give it infinite size.
@(private)
contains_by_value :: proc(c: Checker, id, target: Type_Id, inout visited: [dynamic]Type_Id) -> bool {
	inner :: proc(c: Checker, t, target: Type_Id, inout visited: [dynamic]Type_Id) -> bool { return t == target || contains_by_value(c, t, target, inout visited) }
	for v in visited { if v == id { return false } }
	append(inout visited, id)
	t := c.types.all[id]
	if is_settled(t) { return false }
	#partial switch t.kind {
	case .Array: return inner(c, t.elem, target, inout visited)
	case .Struct, .Tuple:
		for i in 0..<int(t.fields.count) { if inner(c, field_of(c.types, id, i).type, target, inout visited) { return true } }
	case .Union:
		for i in 0..<int(t.variants.count) { if inner(c, variant_of(c.types, id, i), target, inout visited) { return true } }
	}
	return false
}

// Size and alignment on the 64-bit targets FTLC supports, as the generated C lays values out.
Layout :: struct { size, align: int }

layout :: proc(c: Checker, id: Type_Id) -> Layout {
	known: map[Type_Id]Layout
	return layout_in(c, inout known, id)
}

// `known` has the types that were met before: one that holds two of the next, and so on, is a tree of them.
@(private="file")
layout_in :: proc(c: Checker, inout known: map[Type_Id]Layout, id: Type_Id) -> Layout {
	if id in known { return known[id] }
	l := compute_layout(c, inout known, id)
	known[id] = l
	return l
}

@(private="file")
compute_layout :: proc(c: Checker, inout known: map[Type_Id]Layout, id: Type_Id) -> Layout {
	round :: proc(n, to: int) -> int { return (n + to - 1) / to * to }
	t := c.types.all[id]
	#partial switch t.kind {
	case .Bool: return Layout{1, 1}
	case .Int, .Enum, .Float, .Rune: return Layout{t.bits/8, t.bits/8}
	case .String, .Slice:            return Layout{16, 8}
	case .Dynamic:                   return Layout{24, 8}
	case .Map:                       return Layout{48, 8}
	case .Array:
		l := layout_in(c, inout known, t.elem)
		return Layout{MAX_SIZE+1 if l.size > MAX_SIZE/max(t.count, 1) else l.size*max(t.count, 1), l.align}
	case .Struct, .Tuple:
		size, align := 0, 1
		for i in 0..<int(t.fields.count) {
			l := layout_in(c, inout known, field_of(c.types, id, i).type)
			size, align = min(round(size, l.align)+l.size, MAX_SIZE+1), max(align, l.align)
		}
		return Layout{max(round(size, align), 1), align}
	case .Union:
		size := 0
		for i in 0..<int(t.variants.count) { size = max(size, layout_in(c, inout known, variant_of(c.types, id, i)).size) }
		return Layout{8+round(size, 8), 8}
	}
	return Layout{8, 8}
}
