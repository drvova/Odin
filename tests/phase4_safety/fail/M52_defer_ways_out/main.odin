// expect: E0658 10:1
// Two ways out of each loop, and what is deferred there has the next loop in it: twice as much code with every level. It is refused
// before it fills the memory.
package main

import "std:fmt"

in_range :: proc(x: int) -> bool { return x < 9 }

main :: proc() {
	x := 1
	for _ in 0..<1 {
		defer {
			for _ in 0..<1 {
				defer {
					for _ in 0..<1 {
						defer {
							for _ in 0..<1 {
								defer {
									for _ in 0..<1 {
										defer {
											for _ in 0..<1 {
												defer {
													for _ in 0..<1 {
														defer {
															for _ in 0..<1 {
																defer {
																	for _ in 0..<1 {
																		defer {
																			for _ in 0..<1 {
																				defer {
																					for _ in 0..<1 {
																						defer {
																							for _ in 0..<1 {
																								defer {
																									for _ in 0..<1 {
																										defer {
																											for _ in 0..<1 {
																												defer {
																													for _ in 0..<1 {
																														defer {
																															for _ in 0..<1 {
																																defer {
																																	for _ in 0..<1 {
																																		defer {
																																			for _ in 0..<1 {
																																				defer {
																																					x += 1
																																				}
																																				if x > 5 { continue }
																																				if !in_range(x) { break }
																																			}
																																		}
																																		if x > 5 { continue }
																																		if !in_range(x) { break }
																																	}
																																}
																																if x > 5 { continue }
																																if !in_range(x) { break }
																															}
																														}
																														if x > 5 { continue }
																														if !in_range(x) { break }
																													}
																												}
																												if x > 5 { continue }
																												if !in_range(x) { break }
																											}
																										}
																										if x > 5 { continue }
																										if !in_range(x) { break }
																									}
																								}
																								if x > 5 { continue }
																								if !in_range(x) { break }
																							}
																						}
																						if x > 5 { continue }
																						if !in_range(x) { break }
																					}
																				}
																				if x > 5 { continue }
																				if !in_range(x) { break }
																			}
																		}
																		if x > 5 { continue }
																		if !in_range(x) { break }
																	}
																}
																if x > 5 { continue }
																if !in_range(x) { break }
															}
														}
														if x > 5 { continue }
														if !in_range(x) { break }
													}
												}
												if x > 5 { continue }
												if !in_range(x) { break }
											}
										}
										if x > 5 { continue }
										if !in_range(x) { break }
									}
								}
								if x > 5 { continue }
								if !in_range(x) { break }
							}
						}
						if x > 5 { continue }
						if !in_range(x) { break }
					}
				}
				if x > 5 { continue }
				if !in_range(x) { break }
			}
		}
		if x > 5 { continue }
		if !in_range(x) { break }
	}
	fmt.println(x)
}
