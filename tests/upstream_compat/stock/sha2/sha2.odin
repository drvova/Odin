// What the harness of `tier2/sha256` calls, by the real `core:crypto/sha2`. Safe Odin has no `when T == X`, so the
// port names each of the two generic versions.
package stock_sha2

import real "core:crypto/sha2"

Context_256 :: real.Context_256
Context_512 :: real.Context_512

init_224     :: real.init_224
init_256     :: real.init_256
init_384     :: real.init_384
init_512     :: real.init_512
init_512_256 :: real.init_512_256

update_256 :: proc(ctx: ^Context_256, data: []u8) { real.update(ctx, data) }
update_512 :: proc(ctx: ^Context_512, data: []u8) { real.update(ctx, data) }

final_256 :: proc(ctx: ^Context_256, hash: []u8, finalize_clone := false) { real.final(ctx, hash, finalize_clone) }
final_512 :: proc(ctx: ^Context_512, hash: []u8, finalize_clone := false) { real.final(ctx, hash, finalize_clone) }

clone_256 :: proc(ctx: ^Context_256, other: Context_256) { other := other; real.clone(ctx, &other) }
