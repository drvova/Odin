package a

import "priv"

value :: proc() -> int { return priv.value() }
