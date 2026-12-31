// What a document says.
package value

Null    :: struct {}
Integer :: i64
Float   :: f64
Boolean :: bool
Array   :: [dynamic]Value
Object  :: map[String]Value

// `nil` is what a document that could not be read says, and is written as `null`.
Value :: union {
	Null,
	Integer,
	Float,
	Boolean,
	String,
	[dynamic]Value,
	map[String]Value,
}

clone_value :: proc(value: Value) -> Value {
	return clone(value)
}

// The order of members does not count, the kind of a number does: 1 is not 1.0. A NaN is equal to a NaN.
equal :: proc(a, b: Value) -> bool {
	#partial switch x in a {
	case Null:
		#partial switch y in b { case Null: return true }
	case Integer:
		#partial switch y in b { case Integer: return x == y }
	case Float:
		#partial switch y in b { case Float: return x == y || x != x && y != y }
	case Boolean:
		#partial switch y in b { case Boolean: return x == y }
	case String:
		#partial switch y in b { case String: return x == y }
	case Array:
		#partial switch y in b {
		case Array:
			if len(x) != len(y) {
				return false
			}
			for i in 0..<len(x) {
				if !equal(x[i], y[i]) {
					return false
				}
			}
			return true
		}
	case Object:
		#partial switch y in b {
		case Object:
			if len(x) != len(y) {
				return false
			}
			for key, elem in x {
				if key not_in y || !equal(elem, y[key]) {
					return false
				}
			}
			return true
		}
	case:
		return b == nil
	}
	return false
}

string_value :: proc(s: string) -> Value {
	return clone(s)
}

// Adds a member to an object or replaces it. False, and `elem` is gone, if `value` is no object.
object_set :: proc(inout value: Value, key: string, sink elem: Value) -> bool {
	#partial switch inout object in value {
	case Object:
		object[clone(key)] = elem
		return true
	}
	return false
}

// False if there was no such member.
object_remove :: proc(inout value: Value, key: string) -> bool {
	#partial switch inout object in value {
	case Object:
		if key in object {
			delete_key(inout object, key)
			return true
		}
	}
	return false
}

// False, and `elem` is gone, if `value` is no array.
array_append :: proc(inout value: Value, sink elem: Value) -> bool {
	#partial switch inout array in value {
	case Array:
		append(inout array, sink elem)
		return true
	}
	return false
}

// Members of an object, elements of an array, 0 for everything else.
length :: proc(value: Value) -> int {
	#partial switch x in value {
	case Array:  return len(x)
	case Object: return len(x)
	}
	return 0
}
