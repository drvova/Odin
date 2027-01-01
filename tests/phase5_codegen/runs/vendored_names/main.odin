// Two packages define the same in C, and one is called as the other could have been. Both they and their directory check an index in the same generic.
package main

import "std:fmt"
import "my_lib"

main :: proc() { fmt.println(my_lib.value(), my_lib.other(), my_lib.at([]int{3, 4}, 1)) }
