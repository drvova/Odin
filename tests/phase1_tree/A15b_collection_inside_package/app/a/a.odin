package a

import "inner"

value :: proc() -> int { return inner.secret() }
