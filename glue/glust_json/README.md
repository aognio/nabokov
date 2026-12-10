# glust_json

JSON values for Glust programs, over the `serde_json` crate.

```gleam
import glust_json.{Array, Int, Object, String}

let text = glust_json.to_string(Object([#("tags", Array([String("ann")])), #("n", Int(2))]))
// {"tags":["ann"],"n":2}
let assert Ok(json) = glust_json.parse(text)
let assert Ok(tags) = glust_json.field(json, "tags")
```

- `Json` is a plain Gleam tree: `Null`, `Bool`, `Int`, `Float`, `String`,
  `Array`, `Object` (a list of pairs, in order).
- `parse` returns `ParseError(message, line, column)` on bad input.
- Numbers that fit in a 64-bit `Int` and have no fraction are `Int`.
- NaN and infinity encode as `null` (JSON has neither).
- Repeated object keys: the first one wins, when encoding and in `field`.

Tests: `glust test --path glue/glust_json`.
