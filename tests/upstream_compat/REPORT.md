# Upstream compatibility report

Written by `tools/check_upstream.sh --update`; do not edit. It shows what `odin check --all-errors` says about every package directory in
`base/`, `core/` and `vendor/` on x86-64 Linux: files for other systems and branches of `when` that are not taken are not looked at.
Safe Odin is a subset, so rejecting nearly all of upstream is the expected result; the gate is that it never crashes, panics or hangs.

| | Packages | Accepted | Rejected | Crashed, panicked or timed out |
|---|---:|---:|---:|---:|
| `base/` | 4 | 0 | 4 | 0 |
| `core/` | 303 | 11 | 292 | 0 |
| `vendor/` | 95 | 10 | 85 | 0 |
| all | 402 | 21 | 381 | 0 |

## Top 15 unsupported features (`E0658`), 23653 in all, 82 kinds

| | Feature | Occurrences | Files | Most of them in |
|---:|---|---:|---:|---|
| 1 | `or_return` | 3932 | 219 | `core/math/big/private.odin` (341), `core/math/big/prime.odin` (168) |
| 2 | attribute `require_results` here | 3365 | 227 | `core/simd/x86/avx512f.odin` (796), `core/simd/x86/sse2.odin` (204) |
| 3 | calling convention "contextless" | 2401 | 284 | `core/sys/linux/sys.odin` (297), `core/math/bits/bits.odin` (73) |
| 4 | attribute `enable_target_feature` here | 1887 | 44 | `core/simd/x86/avx512f.odin` (849), `core/simd/x86/sse2.odin` (223) |
| 5 | calling convention "c" | 1452 | 40 | `core/simd/x86/avx512f.odin` (521), `core/simd/x86/sse2.odin` (205) |
| 6 | `context` | 1309 | 203 | `core/math/big/internal.odin` (100), `core/math/big/private.odin` (72) |
| 7 | attribute `objc_name` here | 836 | 26 | `core/sys/darwin/Foundation/NSScript_macos.odin` (156), `core/sys/darwin/Foundation/NSXML_macos.odin` (127) |
| 8 | attribute `objc_type` here | 836 | 26 | `core/sys/darwin/Foundation/NSScript_macos.odin` (156), `core/sys/darwin/Foundation/NSXML_macos.odin` (127) |
| 9 | attribute `objc_selector` here | 800 | 26 | `core/sys/darwin/Foundation/NSScript_macos.odin` (156), `core/sys/darwin/Foundation/NSXML_macos.odin` (112) |
| 10 | `#no_bounds_check` | 704 | 101 | `core/slice/hodgepodge_sort.odin` (72), `core/compress/deflate/deflate.odin` (52) |
| 11 | a `where` clause | 640 | 74 | `core/simd/x86/avx512f.odin` (197), `core/simd/x86/avx2.odin` (59) |
| 12 | `using` fields | 566 | 60 | `vendor/directx/dxgi/dxgi.odin` (129), `core/odin/ast/ast.odin` (92) |
| 13 | procedure groups | 539 | 146 | `core/math/big/internal.odin` (77), `core/math/big/public.odin` (31) |
| 14 | `foreign import` inside `when` | 368 | 138 | `vendor/lua/5.1/lua.odin` (8), `vendor/lua/5.2/lua.odin` (8) |
| 15 | `#caller_location` | 365 | 70 | `core/strings/strings.odin` (34), `core/bytes/bytes.odin` (31) |

A place that several packages reach counts once. 165 packages (64 of them in `vendor/`) stop before their types are checked,
because of syntax or of the package tree, so what else they use is not in these numbers.

## All errors by code, 84026 in all

| Code | Occurrences | `base/` | `core/` | `vendor/` | The most frequent one |
|---|---:|---:|---:|---:|---|
| E0133 | 31368 | 31 | 28273 | 3064 | field access through a raw pointer requires an `unsafe` block |
| E0658 | 23653 | 75 | 22345 | 1233 | `or_return`: not supported by Safe Odin yet |
| E0412 | 7876 | 0 | 7271 | 605 | expected a type |
| E0425 | 5051 | 2 | 4744 | 305 | undeclared name `copy` |
| E0282 | 4794 | 0 | 4737 | 57 | cannot infer the type of this literal |
| E0308 | 2840 | 0 | 2836 | 4 | expected 1 return value, found 2 |
| E0277 | 1844 | 0 | 734 | 1110 | a global cannot own or borrow memory: `Message_Pattern` |
| E0432 | 1776 | 0 | 1738 | 38 | `base:runtime` is not part of the safe standard library |
| E0608 | 1695 | 0 | 1695 | 0 | cannot index into `^<invalid>` |
| E0061 | 703 | 0 | 703 | 0 | wrong number of arguments to `delete` |
| E0594 | 637 | 0 | 628 | 9 | cannot assign to `buf[..]`: a slice is a shared borrow of its elements |
| E0381 | 461 | 0 | 461 | 0 | uninitialized values are not allowed |
| E0435 | 302 | 0 | 301 | 1 | a global's initial value must be a compile-time constant |
| E0609 | 213 | 0 | 213 | 0 | type `[dynamic]u8` has no field `allocator` |
| E0428 | 191 | 0 | 185 | 6 | the name `_` is declared twice |
| E0101 | 188 | 0 | 105 | 83 | undeclared collection `vendor` |
| E0369 | 141 | 0 | 140 | 1 | operator `<<` cannot be applied to `untyped rune` |
| E0423 | 105 | 0 | 102 | 3 | expected a value, found type `Curve` |
| E0391 | 92 | 0 | 0 | 92 | `XAAndroidBufferQueueItf` is defined in terms of itself |
| E0599 | 42 | 0 | 42 | 0 | enum `Odin_OS_Type` has no member `UEFI` |
| E0596 | 18 | 0 | 18 | 0 | cannot iterate over a shared slice by `inout` |
| E0001 | 16 | 6 | 10 | 0 | expected a type |
| E0605 | 11 | 0 | 11 | 0 | cannot convert `Filter_Strategy` to `Row_Filter` |
| E0004 | 4 | 0 | 4 | 0 | reading variant `[2]u8` of `Alpha_Key` without handling the others |
| E0603 | 3 | 0 | 3 | 0 | `sqrt` is private to package `std:math` |
| E0560 | 1 | 0 | 1 | 0 | struct `Operation` has no such field |
| E0600 | 1 | 0 | 1 | 0 | operator `~` cannot be applied to `rune` |

## Packages that are accepted as they are

Most of them hold nothing for x86-64 Linux, or generic procedures only, whose bodies are checked where they are used.

`core/simd/arm`, `core/slice/heap`, `core/sys/darwin/CoreFoundation`, `core/sys/darwin/CoreGraphics`, `core/sys/darwin/CoreText`, `core/sys/darwin/IOKit`, `core/sys/darwin/ObjectiveC`, `core/sys/darwin/Security`, `core/sys/kqueue`, `core/sys/uefi`, `core/sys/wasm/wasi`, `vendor/darwin/CloudKit`, `vendor/darwin/CoreHaptics`, `vendor/darwin/CoreLocation`, `vendor/darwin/CoreMedia`, `vendor/darwin/LocalAuthentication`, `vendor/darwin/Metal`, `vendor/darwin/MetalFX`, `vendor/darwin/ModelIO`, `vendor/windows/GameInput`, `vendor/windows/XAudio2`.
