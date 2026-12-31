// drops in run: 17
// prints: 2 | 2 1 | 3342 | 5 | true
package main

import "std:fmt"

size :: proc(s: string) -> int { return len(s) }

run :: proc() {
	yes := true
	xs := []String{clone("a"), clone("b")} if yes else []String{clone("c")}
	fmt.print(len(xs), "| ")
	ys := []String{clone("a")} if !yes else nil
	fmt.print(size(clone("ab") if yes else "x"), len(ys)+1, "| ")
	for i in 0..<4 { fmt.print(size((clone("ab") if i > 1 else clone("abc")) if i != 2 else clone("abcd"))) }
	total := 0
	for i in 0..<3 {
		zs := []String{clone("ab"), clone("c")} if i%2 == 0 else []String{clone("c")}
		total += len(zs[0])
		if i == 1 { continue }
	}
	fmt.println(" |", total, "|", yes && len([]String{clone("ab")}) == 1)
}

main :: proc() { run() }
