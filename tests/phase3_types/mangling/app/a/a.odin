package a

import "json"

parse :: proc() {
	json.parse()
}

id :: proc(x: $T) -> T {
	return x
}
