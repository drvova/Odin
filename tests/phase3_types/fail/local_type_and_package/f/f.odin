// The type has the place of the local one of `f` in its name, which does not make them the same.
package f

X_at72 :: struct { a: int, b: int }

mk :: proc() -> X_at72 { return X_at72{1, 2} }
