# json

JSON as RFC 8259 has it, in Safe Odin without `unsafe`. The names follow Odin's `core:encoding/json`.

```odin
value, err, pos := json.parse_string(text)              // or parse_bytes, or parse_chunks for a document in pieces
if err != .None { fmt.println(err, pos.line, pos.column) }

json.object_set(inout value, "seen", json.Boolean(true))
#partial switch object in value {
case json.Object: fmt.println(len(object), "seen" in object)
}

compact, _ := json.unparse(value, json.Marshal_Options{sort_maps_by_key = true})
pretty, _ := json.unparse(value, json.Marshal_Options{pretty = true})
```

- `Value` is a union of `Null`, `Integer` (`i64`), `Float` (`f64`), `Boolean`, `String`, `Array` and `Object`, which owns all that is in it.
- `parse_*` take a limit for how deep a document nests, `MAX_DEPTH` (128) by default. Reading, writing and dropping a value recurse that deep.
- Errors are trailing commas, two members of one name, invalid UTF-8, half a surrogate pair in `\u` escapes, and everything else that the grammar does not have.
- A number without `.` and `e` is an `Integer`, which wraps to 64 bits if it is larger, as in `core:`. With `parse_integers = false` every number is a `Float`.
  Floats are rounded correctly; what is too large is an infinity, which `unparse` refuses.
- `make_tokenizer`, `next_token` and `last_token` are the lexer alone. It takes text in pieces of any size and gives the same tokens for each way to cut it.

Unlike `core:encoding/json`, zero bytes after the value and lone surrogates are errors, and `is_valid` finds members of the same name.

The fast path for reading floats (`writer/strconv/fast_float.odin`) comes from fast_float by way of `core:strconv`, under the Boost Software License.
