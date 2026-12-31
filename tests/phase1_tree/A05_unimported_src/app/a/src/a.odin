package a

import "../../b"

@(test)
t :: proc() { assert(b.value() == 2) }
