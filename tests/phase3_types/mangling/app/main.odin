package main

import "std:fmt"
import "a"
import "b"
import "a__b"

// Would collide with app/a's `parse` and app/a__b's `c` if names were joined carelessly.
a__parse :: proc() {}
b__c :: proc() {}

main :: proc() {
	a.parse()
	b.parse()
	a__b.c()
	a__parse()
	b__c()
	fmt.println(a.id(1), a.id("s"))
}
