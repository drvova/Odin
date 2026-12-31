package b

import "json"

value :: proc() -> int {
	return json.version()
}
