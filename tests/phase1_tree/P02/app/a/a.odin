package a

import "json"

value :: proc() -> int {
	return json.version()
}
