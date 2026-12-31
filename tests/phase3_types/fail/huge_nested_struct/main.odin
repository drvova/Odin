// expect: E0308
package main

// Two of the next one each: the size has to be found without looking at 2^60 fields.
S0 :: struct { a, b: S1 }
S1 :: struct { a, b: S2 }
S2 :: struct { a, b: S3 }
S3 :: struct { a, b: S4 }
S4 :: struct { a, b: S5 }
S5 :: struct { a, b: S6 }
S6 :: struct { a, b: S7 }
S7 :: struct { a, b: S8 }
S8 :: struct { a, b: S9 }
S9 :: struct { a, b: S10 }
S10 :: struct { a, b: S11 }
S11 :: struct { a, b: S12 }
S12 :: struct { a, b: S13 }
S13 :: struct { a, b: S14 }
S14 :: struct { a, b: S15 }
S15 :: struct { a, b: S16 }
S16 :: struct { a, b: S17 }
S17 :: struct { a, b: S18 }
S18 :: struct { a, b: S19 }
S19 :: struct { a, b: S20 }
S20 :: struct { a, b: S21 }
S21 :: struct { a, b: S22 }
S22 :: struct { a, b: S23 }
S23 :: struct { a, b: S24 }
S24 :: struct { a, b: S25 }
S25 :: struct { a, b: S26 }
S26 :: struct { a, b: S27 }
S27 :: struct { a, b: S28 }
S28 :: struct { a, b: S29 }
S29 :: struct { a, b: S30 }
S30 :: struct { a, b: S31 }
S31 :: struct { a, b: S32 }
S32 :: struct { a, b: S33 }
S33 :: struct { a, b: S34 }
S34 :: struct { a, b: S35 }
S35 :: struct { a, b: S36 }
S36 :: struct { a, b: S37 }
S37 :: struct { a, b: S38 }
S38 :: struct { a, b: S39 }
S39 :: struct { a, b: S40 }
S40 :: struct { a, b: S41 }
S41 :: struct { a, b: S42 }
S42 :: struct { a, b: S43 }
S43 :: struct { a, b: S44 }
S44 :: struct { a, b: S45 }
S45 :: struct { a, b: S46 }
S46 :: struct { a, b: S47 }
S47 :: struct { a, b: S48 }
S48 :: struct { a, b: S49 }
S49 :: struct { a, b: S50 }
S50 :: struct { a, b: S51 }
S51 :: struct { a, b: S52 }
S52 :: struct { a, b: S53 }
S53 :: struct { a, b: S54 }
S54 :: struct { a, b: S55 }
S55 :: struct { a, b: S56 }
S56 :: struct { a, b: S57 }
S57 :: struct { a, b: S58 }
S58 :: struct { a, b: S59 }
S59 :: struct { a, b: S60 }
S60 :: struct { a: u8 }

main :: proc() { x: S0 }
