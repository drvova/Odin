// What Safe Odin has built in and stock Odin has not, for stage 0 only.
package boot

import "base:intrinsics"
import "base:runtime"
import "core:os"
import "core:strings"

// Text is never changed in place, so only arrays and tables need memory of their own.
clone :: proc(x: $T) -> T {
	when intrinsics.type_is_dynamic_array(T) {
		out := make(T, len(x), max(len(x), 1))
		for v, i in x { out[i] = clone(v) }
		return out
	} else when intrinsics.type_is_map(T) {
		out: T
		for k, v in x { out[k] = clone(v) }
		return out
	} else {
		out := x
		value := any{&out, typeid_of(T)}
		deepen(value.data, type_info_of(T))
		return out
	}
}

// A place for a part of an array: what is lent is the elements.
ref :: proc(x: $T) -> ^T { return new_clone(x) }

@(private)
deepen :: proc(at: rawptr, type: ^runtime.Type_Info) {
	#partial switch t in runtime.type_info_base(type).variant {
	case ^runtime.Type_Info_Struct:
		for i in 0..<int(t.field_count) { deepen(rawptr(uintptr(at)+t.offsets[i]), t.types[i]) }
	case ^runtime.Type_Info_Array:
		for i in 0..<t.count { deepen(rawptr(uintptr(at)+uintptr(i*t.elem_size)), t.elem) }
	case ^runtime.Type_Info_Dynamic_Array:
		raw := (^runtime.Raw_Dynamic_Array)(at)
		if raw.len == 0 { raw^ = {allocator = context.allocator}; return }
		size := raw.len*t.elem_size
		data, _ := runtime.mem_alloc(size, max(t.elem.align, 8))
		runtime.mem_copy(raw_data(data), raw.data, size)
		raw^ = {raw_data(data), raw.len, raw.len, context.allocator}
		for i in 0..<raw.len { deepen(rawptr(uintptr(raw.data)+uintptr(i*t.elem_size)), t.elem) }
	case ^runtime.Type_Info_Map:
		assert((^runtime.Raw_Map)(at).len == 0, "stage 0 cannot copy a table inside of something else")
	}
}

// The parts of the runtime that std: refers to.
@(export) odin_leak :: proc "c" (data: rawptr) {}
@(export) odin_arg_count :: proc "c" () -> int { return len(os.args) }
@(export) odin_arg :: proc "c" (i: int) -> cstring {
	context = runtime.default_context()
	return strings.clone_to_cstring(os.args[i])
}
