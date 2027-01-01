// Stage 0 compiles one program, which is not nested deeply, so it makes do with the stack it has.
package safe_os

run_on_stack :: proc(size: int, start: proc()) -> bool { start(); return true }
