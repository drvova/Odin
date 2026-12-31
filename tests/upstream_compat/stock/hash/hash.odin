// What the harness of `tier2/hash` calls, by the real `core:hash`. The port has no `u128`, so it returns two halves.
package stock_hash

import real "core:hash"

adler32    :: real.adler32
djb2       :: real.djb2
djbx33a    :: real.djbx33a
fnv32      :: real.fnv32
fnv64      :: real.fnv64
fnv32_no_a :: real.fnv32_no_a
fnv64_no_a :: real.fnv64_no_a
fnv32a     :: real.fnv32a
fnv64a     :: real.fnv64a
jenkins    :: real.jenkins
murmur32   :: real.murmur32
murmur64a  :: real.murmur64a
murmur64b  :: real.murmur64b
sdbm       :: real.sdbm

ginger_hash8  :: real.ginger_hash8
ginger_hash16 :: real.ginger_hash16
ginger8       :: real.ginger8
ginger16      :: real.ginger16

crc16_ccitt_0x1021     :: real.crc16_ccitt_0x1021
crc32                  :: real.crc32
crc32_copy             :: real.crc32_copy
crc32_combine          :: real.crc32_combine
crc64_ecma_182         :: real.crc64_ecma_182
crc64_xz               :: real.crc64_xz
crc64_iso_3306         :: real.crc64_iso_3306
crc64_iso_3306_inverse :: real.crc64_iso_3306_inverse

Hash128 :: struct {
	low:  u64,
	high: u64,
}

murmur3_x86_32 :: real.murmur3_x86_32

murmur3_x86_128 :: proc(data: []u8, seed: u32 = 0) -> Hash128 { return halves(real.murmur3_x86_128(data, seed)) }
murmur3_x64_128 :: proc(data: []u8, seed: u32 = 0) -> Hash128 { return halves(real.murmur3_x64_128(data, seed)) }

@(private)
halves :: proc(h: u128) -> Hash128 { return {low = u64(h), high = u64(h >> 64)} }
