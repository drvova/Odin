package safe_fmt

import core "core:fmt"
import text "core:strings"

print      :: core.print
println    :: core.println
printf     :: core.printf
printfln   :: core.printfln
eprint     :: core.eprint
eprintln   :: core.eprintln
eprintf    :: core.eprintf
eprintfln  :: core.eprintfln
aprint     :: core.aprint
aprintln   :: core.aprintln
aprintf    :: core.aprintf
aprintfln  :: core.aprintfln
// `b` is a `strings.Builder` or its bytes: one is laid out like the other.
sbprint    :: proc(b: ^$T, args: ..any)                 { core.sbprint((^text.Builder)(b), ..args) }
sbprintln  :: proc(b: ^$T, args: ..any)                 { core.sbprintln((^text.Builder)(b), ..args) }
sbprintf   :: proc(b: ^$T, format: string, args: ..any) { core.sbprintf((^text.Builder)(b), format, ..args) }
sbprintfln :: proc(b: ^$T, format: string, args: ..any) { core.sbprintfln((^text.Builder)(b), format, ..args) }
