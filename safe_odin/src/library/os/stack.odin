package os

foreign import stack_impl "os.c"
@(private)
foreign stack_impl {
	os_on_stack :: proc(size: i64, start: proc()) -> i32 ---
}

// Runs `start` on a stack of `size` bytes, and waits for it. For recursion that may go deeper than the stack
// of the system allows, which is 8 MB on Linux and macOS and 1 or 2 MB on Windows. False if there is
// no room for such a stack; nothing ran then.
run_on_stack :: proc(size: int, start: proc()) -> bool {
	assert(start != nil, "there is no procedure to run")
	ran: i32
	unsafe { ran = os_on_stack(i64(size), start) }
	return ran != 0
}
