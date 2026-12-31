// What Safe Odin has built in for `std:os`.
package safe_os

import "core:os"

exit :: proc(code: int) -> ! { os.exit(code) }
