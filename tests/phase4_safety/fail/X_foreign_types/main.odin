// expect: E0658
package main

foreign import libc "system:c"
foreign libc { LIMIT :: 3 }

main :: proc() {}
