// Type checker for Safe Odin: AST in, typed HIR out. Packages are checked bottom-up; a package can
// only see its children, so sibling subtrees never influence each other.
package sema

import "base:runtime"
import "core:fmt"
import "core:strings"

Type_Kind :: enum {
	Invalid, Void, Bool, Int, Float, Rune, String, Cstring, Rawptr,
	Untyped_Int, Untyped_Float, Untyped_Rune, Untyped_Nil, Untyped_Zero,
	Pointer, Multi_Pointer, Array, Slice, Dynamic, Map, Struct, Enum, Union, Proc, Thread, Tuple,
	Ref, // borrow; exists only in MIR
}

Field :: struct {
	name: string,
	type: ^Type,
	span: Span,
}

Enum_Member :: struct {
	name:  string,
	value: i128,
}

Param :: struct {
	name:    string,
	type:    ^Type,
	mode:    Mode,
	default: Node_Id,
	span:    Span,
}

// Types are interned by `cname`, so pointer equality is type equality.
Type :: struct {
	kind:     Type_Kind,
	name:     string, // for diagnostics
	cname:    string,
	bits:     int,
	signed:   bool,
	elem:     ^Type,         // Map: of its values
	key:      ^Type,         // Map
	text:     bool,          // Dynamic: `String`, the owned text
	count:    i64,
	fields:   []Field,       // Struct, Tuple
	variants: []^Type,       // Union
	no_nil:   bool,
	members:  []Enum_Member, // Enum
	params:   []Param,       // Proc
	result:   ^Type,         // Proc; Void, a type or a Tuple
	entity:   ^Entity,       // the declaration of a named type
	args:     []^Type,       // of a parametric struct
	mut:      bool,          // Ref

	pending:  bool,          // its fields or variants are still being resolved

	drop_known, drop_result:     bool,
	borrow_known, borrow_result: bool,
}

// The universe. Written once by `init_universe`.
t_invalid, t_void, t_bool, t_int, t_uint, t_u8, t_i32, t_i64, t_f32, t_f64, t_rune, t_string, t_cstring, t_rawptr: ^Type
t_untyped_int, t_untyped_float, t_untyped_rune, t_untyped_nil, t_untyped_zero, t_thread, t_owned, t_os, t_arch: ^Type
@(private) interned: map[string]^Type
@(private) builtin_types: map[string]^Type
@(private) c_types: map[string]^Type
@(private) type_allocator: runtime.Allocator // interned types outlive the arena of whoever asks for them

@(private)
init_universe :: proc() {
	if t_int != nil { return }
	type_allocator = context.allocator
	basic :: proc(kind: Type_Kind, name: string, bits := 0, signed := false) -> ^Type {
		t := new_clone(Type{kind = kind, name = name, cname = name, bits = bits, signed = signed})
		interned[name] = t
		return t
	}
	t_invalid = basic(.Invalid, "<invalid>")
	t_void    = basic(.Void, "void")
	t_bool    = basic(.Bool, "bool")
	t_int     = basic(.Int, "int", 64, true)
	t_uint    = basic(.Int, "uint", 64, false)
	t_u8      = basic(.Int, "u8", 8, false)
	t_i32     = basic(.Int, "i32", 32, true)
	t_i64     = basic(.Int, "i64", 64, true)
	t_f32     = basic(.Float, "f32", 32)
	t_f64     = basic(.Float, "f64", 64)
	t_rune    = basic(.Rune, "rune", 32, true)
	t_string  = basic(.String, "string")
	t_cstring = basic(.Cstring, "cstring")
	t_rawptr  = basic(.Rawptr, "rawptr")
	t_untyped_int   = basic(.Untyped_Int, "untyped integer")
	t_untyped_float = basic(.Untyped_Float, "untyped float")
	t_untyped_rune  = basic(.Untyped_Rune, "untyped rune")
	t_untyped_nil   = basic(.Untyped_Nil, "untyped nil")
	t_untyped_zero  = basic(.Untyped_Zero, "untyped {}")
	t_thread        = basic(.Thread, "Thread")
	t_owned = basic(.Dynamic, "String")
	t_owned.elem, t_owned.text, t_owned.cname = t_u8, true, "odin_owned_string"
	for t in ([]^Type{t_bool, t_int, t_uint, t_u8, t_i32, t_i64, t_f32, t_f64, t_rune, t_string, t_owned, t_cstring, t_rawptr}) {
		builtin_types[t.name] = t
	}
	builtin_types["byte"] = t_u8
	builtin_types["i8"]  = basic(.Int, "i8", 8, true)
	builtin_types["i16"] = basic(.Int, "i16", 16, true)
	builtin_types["u16"] = basic(.Int, "u16", 16, false)
	builtin_types["u32"] = basic(.Int, "u32", 32, false)
	builtin_types["u64"] = basic(.Int, "u64", 64, false)
	builtin_types["uintptr"] = basic(.Int, "uintptr", 64, false)

	c_types["int"], c_types["uint"], c_types["short"], c_types["ushort"] = t_i32, builtin_types["u32"], builtin_types["i16"], builtin_types["u16"]
	c_types["longlong"], c_types["ulonglong"], c_types["size_t"], c_types["ssize_t"] = t_i64, builtin_types["u64"], t_uint, t_int
	c_types["long"]  = t_i32 if ODIN_OS == .Windows else t_i64
	c_types["ulong"] = builtin_types["u32"] if ODIN_OS == .Windows else builtin_types["u64"]
	c_types["schar"], c_types["uchar"], c_types["float"], c_types["double"], c_types["bool"] = builtin_types["i8"], t_u8, t_f32, t_f64, t_bool

	t_os = basic(.Enum, "Odin_OS_Type", 64, true)
	names := [?]string{"Unknown", "Windows", "Darwin", "Linux", "Essence", "FreeBSD", "OpenBSD", "NetBSD", "Haiku", "WASI", "JS", "Orca", "Freestanding"}
	t_os.members = make([]Enum_Member, len(names))
	for n, i in names { t_os.members[i] = {n, i128(i)} }
	t_arch = basic(.Enum, "Odin_Arch_Type", 64, true)
	arches := [?]string{"Unknown", "amd64", "arm64", "i386", "arm32", "wasm32", "wasm64p32", "riscv64"}
	t_arch.members = make([]Enum_Member, len(arches))
	for n, i in arches { t_arch.members[i] = {n, i128(i)} }
}

@(private)
intern :: proc(t: Type) -> ^Type {
	if old, ok := interned[t.cname]; ok { return old }
	n := new_clone(t)
	interned[t.cname] = n
	return n
}

pointer_to :: proc(elem: ^Type) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Pointer, name = fmt.aprintf("^%s", elem.name), cname = bracket("odin_ptr", elem), elem = elem})
}
multi_pointer_to :: proc(elem: ^Type) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Multi_Pointer, name = fmt.aprintf("[^]%s", elem.name), cname = bracket("odin_mptr", elem), elem = elem})
}
slice_of :: proc(elem: ^Type) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Slice, name = fmt.aprintf("[]%s", elem.name), cname = bracket("odin_slice", elem), elem = elem})
}
dynamic_of :: proc(elem: ^Type) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Dynamic, name = fmt.aprintf("[dynamic]%s", elem.name), cname = bracket("odin_dyn", elem), elem = elem})
}
map_of :: proc(key, elem: ^Type) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Map, name = fmt.aprintf("map[%s]%s", key.name, elem.name), cname = bracket("odin_map", key, elem), key = key, elem = elem})
}
array_of :: proc(elem: ^Type, count: i64) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Array, name = fmt.aprintf("[%d]%s", count, elem.name), cname = bracket(fmt.tprintf("odin_arr%d", count), elem), elem = elem, count = count})
}
ref_to :: proc(elem: ^Type, mut: bool) -> ^Type {
	context.allocator = type_allocator
	return intern({kind = .Ref, name = fmt.aprintf("%s %s", "inout" if mut else "in", elem.name), cname = bracket("odin_mut" if mut else "odin_ref", elem), elem = elem, mut = mut})
}
tuple_of :: proc(types: []^Type, names: []string = nil) -> ^Type {
	context.allocator = type_allocator
	fields := make([]Field, len(types))
	parts := make([]string, len(types))
	for t, i in types {
		fields[i] = {name = names[i] if names != nil else fmt.aprintf("%d", i), type = t}
		parts[i] = t.name
	}
	return intern({kind = .Tuple, name = fmt.aprintf("(%s)", strings.join(parts, ", ")), cname = bracket("odin_tuple", ..types), fields = fields})
}
proc_type :: proc(params: []Param, result: ^Type) -> ^Type {
	context.allocator = type_allocator
	b, c := strings.builder_make(), strings.builder_make()
	strings.write_string(&b, "proc(")
	strings.write_string(&c, "odin_proc__of")
	for p, i in params {
		if i > 0 { strings.write_string(&b, ", ") }
		switch p.mode {
		case .None, .In: fmt.sbprintf(&c, "__%s__and", p.type.cname)
		case .Inout:     strings.write_string(&b, "inout "); fmt.sbprintf(&c, "__inout__%s__and", p.type.cname)
		case .Sink:      strings.write_string(&b, "sink ");  fmt.sbprintf(&c, "__sink__%s__and", p.type.cname)
		}
		strings.write_string(&b, p.type.name)
	}
	strings.write_string(&b, ")")
	if result.kind != .Void { fmt.sbprintf(&b, " -> %s", result.name) }
	fmt.sbprintf(&c, "__ret__%s__end", result.cname)
	return intern({kind = .Proc, name = strings.to_string(b), cname = strings.to_string(c), params = params, result = result})
}

is_integer :: proc(t: ^Type) -> bool { return t.kind == .Int || t.kind == .Untyped_Int }
is_untyped :: proc(t: ^Type) -> bool { return t.kind >= .Untyped_Int && t.kind <= .Untyped_Zero }
is_numeric :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Int, .Float, .Rune, .Untyped_Int, .Untyped_Float, .Untyped_Rune: return true
	}
	return false
}
is_raw :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Rawptr, .Cstring: return true
	}
	return false
}

// Why a type has no counterpart in C, or "". Structs are laid out as C does it, so one made of
// fitting fields fits.
foreign_mismatch :: proc(t: ^Type) -> string {
	check :: proc(t: ^Type, visited: ^[dynamic]^Type) -> string {
		for v in visited { if v == t { return "" } }
		append(visited, t)
		#partial switch t.kind {
		case .String:  return "use a `cstring`, or a pointer and a length"
		case .Map: return "the table is laid out by this compiler only"
		case .Slice, .Dynamic: return "pass `raw_data(x)` and `len(x)`"
		case .Union:   return "a tagged union is laid out by this compiler only"
		case .Thread:  return "a thread belongs to this program's runtime"
		case .Tuple:   return "C returns a single value"
		case .Array:
			if t.count == 0 { return "C has no empty arrays" }
			return check(t.elem, visited)
		case .Struct:
			if len(t.fields) == 0 && !t.pending { return "C has no empty structs" }
			for f in t.fields {
				if why := check(f.type, visited); why != "" { return fmt.aprintf("field `%s`: %s", f.name, why) }
			}
		case .Proc:
			for p in t.params {
				if !is_scalar(p.type) { return "callbacks take structs by pointer" }
				if why := check(p.type, visited); why != "" { return why }
			}
			if t.result.kind != .Void && !is_scalar(t.result) { return "callbacks return structs through a pointer" }
			if t.result.kind != .Void { return check(t.result, visited) }
		}
		return ""
	}
	visited: [dynamic]^Type
	return check(t, &visited)
}

has_raw :: proc(t: ^Type) -> bool {
	visited: [dynamic]^Type
	return any_component(t, is_raw, &visited)
}

has_cstring :: proc(t: ^Type) -> bool {
	visited: [dynamic]^Type
	return any_component(t, proc(t: ^Type) -> bool { return t.kind == .Cstring }, &visited)
}

// Passed in registers: an `in` parameter of such a type is a copy, not a pointer to the caller's place.
is_scalar :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Array, .Dynamic, .Map, .Struct, .Union, .Thread, .Tuple: return false
	}
	return true
}

// Whether any component of `t`, seen through owned storage, satisfies `test`. The visited list
// makes this a least fixpoint for types that contain themselves through a dynamic array.
@(private)
any_component :: proc(t: ^Type, test: proc(t: ^Type) -> bool, visited: ^[dynamic]^Type) -> bool {
	if test(t) { return true }
	for v in visited { if v == t { return false } }
	append(visited, t)
	#partial switch t.kind {
	case .Array, .Dynamic: return any_component(t.elem, test, visited)
	case .Map: return any_component(t.key, test, visited) || any_component(t.elem, test, visited)
	case .Struct, .Tuple:
		for f in t.fields { if any_component(f.type, test, visited) { return true } }
	case .Union:
		for v in t.variants { if any_component(v, test, visited) { return true } }
	}
	return false
}

// Whether what `t` consists of is not fully known yet, because a declaration is in the middle of being resolved.
is_pending :: proc(t: ^Type) -> bool {
	visited: [dynamic]^Type
	return any_component(t, proc(t: ^Type) -> bool { return t.pending }, &visited)
}

// Whether a value of type `holder` could contain a slice of memory that belongs to a `target`.
can_point_into :: proc(holder, target: ^Type) -> bool {
	// The element types of either the slices in `t` or the arrays it owns.
	elements :: proc(t: ^Type, slices: bool, out, visited: ^[dynamic]^Type) {
		for v in visited { if v == t { return } }
		append(visited, t)
		#partial switch t.kind {
		case .Array, .Dynamic:
			if !slices { append(out, t.elem) }
			elements(t.elem, slices, out, visited)
		case .Map:
			if !slices { append(out, t.key, t.elem) }
			elements(t.key, slices, out, visited)
			elements(t.elem, slices, out, visited)
		case .String: if slices { append(out, t_u8) }
		case .Slice:
			if slices { append(out, t.elem); elements(t.elem, slices, out, visited) }
		case .Struct, .Tuple: for f in t.fields { elements(f.type, slices, out, visited) }
		case .Union: for v in t.variants { elements(v, slices, out, visited) }
		}
	}
	held, stored, seen, seen_stored: [dynamic]^Type
	elements(holder, true, &held, &seen)
	elements(target, false, &stored, &seen_stored)
	for h in held { for x in stored { if h == x { return true } } }
	return false
}

// Owned values: they have exactly one owner and are dropped when it goes out of scope.
needs_drop :: proc(t: ^Type) -> bool {
	if !t.drop_known {
		visited: [dynamic]^Type
		t.drop_result = any_component(t, proc(t: ^Type) -> bool { return t.kind == .Dynamic || t.kind == .Map || t.kind == .Thread }, &visited)
		t.drop_known = t.drop_result || !is_pending(t)
	}
	return t.drop_result
}

// Values that can hold a borrow, and so must not outlive what they were made from.
has_borrow :: proc(t: ^Type) -> bool {
	if !t.borrow_known {
		visited: [dynamic]^Type
		t.borrow_result = any_component(t, proc(t: ^Type) -> bool { return t.kind == .Slice || t.kind == .String || t.kind == .Ref }, &visited)
		t.borrow_known = t.borrow_result || !is_pending(t)
	}
	return t.borrow_result
}

// `Send`: may move to another thread. Borrows would escape their owner's thread; raw pointers carry no guarantee.
is_send :: proc(t: ^Type) -> bool {
	visited: [dynamic]^Type
	return !any_component(t, proc(t: ^Type) -> bool { return t.kind == .Slice || t.kind == .String || t.kind == .Ref || is_raw(t) }, &visited)
}

// What a global may not hold: memory that is dropped, or a borrow. The text of a constant is neither.
is_unfit_for_global :: proc(t: ^Type) -> bool {
	visited: [dynamic]^Type
	return needs_drop(t) || any_component(t, proc(t: ^Type) -> bool { return t.kind == .Slice || t.kind == .Ref }, &visited)
}

// Whether equal values of `t` can be told by looking at them, as a key of a `map` needs it.
is_key :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Bool, .Int, .Rune, .Enum, .String, .Pointer, .Multi_Pointer, .Rawptr: return true
	case .Dynamic: return t.text
	case .Array: return is_key(t.elem)
	case .Struct:
		for f in t.fields { if !is_key(f.type) { return false } }
		return true
	}
	return false
}

// Whether `t` contains `target` by value, which would give it infinite size.
@(private)
contains_by_value :: proc(t, target: ^Type, visited: ^[dynamic]^Type) -> bool {
	inner :: proc(t, target: ^Type, visited: ^[dynamic]^Type) -> bool { return t == target || contains_by_value(t, target, visited) }
	for v in visited { if v == t { return false } }
	append(visited, t)
	#partial switch t.kind {
	case .Array: return inner(t.elem, target, visited)
	case .Struct, .Tuple:
		for f in t.fields { if inner(f.type, target, visited) { return true } }
	case .Union:
		for v in t.variants { if inner(v, target, visited) { return true } }
	}
	return false
}

// Size and alignment on the 64-bit targets FTLC supports, as the generated C lays values out.
layout :: proc(t: ^Type) -> (size, align: i64) {
	round :: proc(n, to: i64) -> i64 { return (n+to-1)/to*to }
	#partial switch t.kind {
	case .Bool: return 1, 1
	case .Int, .Enum, .Float, .Rune: return i64(t.bits/8), i64(t.bits/8)
	case .String, .Slice: return 16, 8
	case .Dynamic: return 24, 8
	case .Map: return 48, 8
	case .Array:
		s, a := layout(t.elem)
		return MAX_SIZE+1 if s > MAX_SIZE/max(t.count, 1) else s*max(t.count, 1), a
	case .Struct, .Tuple:
		align = 1
		for f in t.fields {
			s, a := layout(f.type)
			size, align = min(round(size, a)+s, MAX_SIZE+1), max(align, a)
		}
		return max(round(size, align), 1), align
	case .Union:
		for v in t.variants {
			s, a := layout(v)
			size, align = max(size, s), max(align, a)
		}
		return 8+round(size, 8), 8
	}
	return 8, 8
}
