package main
import "std:fmt"
KB: u64 : 1024
MB :: KB << 10
MASK :: u32(1) << 5
X: i64 : 3
Y :: i32(X)
N :: min(1, 2)
main :: proc() { fmt.println(MB, MASK, Y, N) }
