package a

import "sub"

value :: proc() -> int {
	return sub.value() + 1
}
