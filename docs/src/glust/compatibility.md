# Glust compatibility report

Glust compiles Gleam to Rust. This page says what works for Nabokov, how
Gleam maps to Rust, what does not work yet, and the risks. It is checked
against the suite run of 2026-12-13 (Glust at patch 0117, see
[Glust patches](patches.md)).

## Summary

- Everything Nabokov uses works: 131 of 131 suite cases pass, and all 414
  package tests (glue packages, libraries, app) and 1149 end-to-end
  checks pass when built with Glust (`tools/test.sh`, 2026-12-14).
- 51 local patches were needed to get here. They fix generated Rust that
  did not compile (a value used after it was moved, Rust keywords, some
  patterns), add missing stdlib functions, and improve the tools (`glust
  test`, error messages).
- The main risk is speed, not correctness: lists and dicts are Rust vectors
  that are copied when reused (see Risks).

## How Gleam maps to Rust

From the Rust that Glust generated for Nabokov (`glust build`, debug):

| Gleam | Rust |
|---|---|
| Package and module `a/b` | One crate; module `a_b` in its own file (`nabokov_core_artifact.rs`) |
| Custom type with one constructor | `struct`, with `#[derive(Clone, Debug, PartialEq)]` |
| Custom type with several constructors | `enum` with the same derives |
| A field that leads back to its own type (`Node(left: Tree, ..)`, `next: Option(Chain)`) | `Box<T>`; built with `Box::new`, opened by field reads and patterns (patch 0051). A list or dict field is not boxed |
| A `case` whose value is a function and whose arms are different closures | Each arm in an `Rc<dyn Fn>`, joined into one closure; the function's type parameters become `'static` (patch 0052) |
| `Int`, `Float`, `Bool`, `String` | `i64`, `f64`, `bool`, `String` |
| `Nil` | `()` |
| `List(a)` | `Vec<T>`, cloned when a value is used again |
| `Option(a)`, `Result(a, e)` | Rust's own `Option<T>` and `Result<T, E>`; `gleam/option` and `gleam/result` are thin wrappers over their methods |
| `Dict(k, v)`, `Set(a)` | `Vec<(K, V)>` and `Vec<K>` |
| `BitArray` | `Vec<u8>` |
| Functions as arguments | `impl Fn(..)` parameters |
| Standard library | Glust's own Rust version of each `gleam/*` module, copied into the crate |
| `main` | Runs on a new thread with a 1 GiB stack, so deep recursion works (`deep_recursion` case: one million nested calls) |

### Externals and glue packages

A glue package (top-level `glue/`) declares a Rust port the way Gleam
declares an Erlang one:

```gleam
@external(erlang, "ports_glust_hash", "sha256_text")
pub fn sha256_text(text: String) -> String
```

The Rust function lives in the package's `ports/ports_glust_hash.rs`, and the
crates it needs are listed in its `glust.toml`:

```toml
[ffi.mappings]
sha2 = { crate_name = "sha2", version = "0.10" }
```

Glust copies the port into the crate and adds the crates to `Cargo.toml`.
The `erlang` target name is reused so the same file still type-checks with
the Gleam compiler. Nabokov's glue packages are `glust_fs`, `glust_hash`,
`glust_json`, `glust_sqlite`, `glust_time` and `glust_uuid`.

## The suite

Unit tests for a Gleam package run with `glust test --path <package>`: every
public, zero-argument `*_test` function under `test/` runs, failures (a failed
`let assert`, `panic`, `todo`) are reported one per line, and the command
exits 1 if any test fails. This needs patch 0004.


`tools/glust-compat/` holds one small Gleam program per language feature,
with the output it must print. `run.sh` transpiles, compiles and runs each
one and prints a table.

```sh
tools/glust-compat/run.sh            # all cases
tools/glust-compat/run.sh strings    # one case
```

All cases share one Cargo target folder outside the repository
(`$GLUST_COMPAT_TARGET`, default `/tmp/glust-compat-target`).

Result on 2026-12-13, with patches 0001 to 0117: **125 of 125 pass**.

| Case | Covers |
|---|---|
| `arithmetic` | Guards with arithmetic, field and tuple access and `<>`; `x / 0`, `x % 0` and `x /. 0.0` are zero, as in Gleam; constants built with `<>` (patch 0037) |
| `field_in_branches` | A record field read as the value of a case branch, with the record read again after the case (patch 0041) |
| `constructor_values` | Constructors passed to functions as values: imported and local, with and without labels, kept in a variable; a module named `box`, a Rust keyword (patch 0040) |
| `as_patterns` | `as` patterns over records and string literals, record patterns mixing positional and labelled arguments, guards, the same names inside and outside lists (patch 0036) |
| `alternatives` | Alternative patterns (`4 \| 6 \| 9 \| 11 -> 30`), with lists and with two subjects (patch 0025) |
| `branch_results` | A variable returned by a `case` branch and used again after the `case` (patch 0019); the same for the last expression of a nested block (patch 0021) |
| `bytes_and_results` | `gleam/bit_array` at its edges (base64 with and without padding, decoding bad input, URL-safe base64, base16, `slice` with a negative length, bad UTF-8) and `result.all`, `values`, `try_recover`, `lazy_or`, `partition`; `echo` prints a valid UTF-8 bit array as a string, as Gleam on Erlang does. No bug found |
| `bit_patterns` | Bit array patterns: byte literals and variables, utf8 literals, a `bytes` rest, guards; `io.println_error` |
| `constants` | Constants holding records, lists, tuples, strings and prelude values, used locally, from another module, in guards and as the base of a record update (patch 0032) |
| `core_shapes` | Shapes that ordinary domain code mixes: string prefix patterns, a field read then the record, case subjects reused in arms, block operands, typed constants, empty lists |
| `custom_types` | Custom types, labelled and unlabelled fields |
| `generic_equality` | `==` on values of a type parameter |
| `deep_recursion` | One million nested calls |
| `destructure_then_reuse` | A variable taken apart by a `let` tuple pattern stays usable afterwards (patch 0043) |
| `curried_functions` | Functions that return functions that return functions (`fn(Int) -> fn() -> Int`, three levels), from named functions, closures and `case` arms; a curried named function passed as a value; a returned function passed to a function parameter (patch 0064) |
| `control_escapes` | `echo` of strings with control characters: `\u{0007}`, `\u{001B}`, `\u{007F}` and C1 codes print as `\u{XXXX}` with four upper-case hex digits, `\f` as `\f`, a no-break space and a combining accent print as they are, as Gleam's Erlang `echo` does |
| `dict_set_edges` | `dict` and `set` at their edges: a duplicate key in `from_list` (the last wins), `upsert`, `merge`, `combine`, `take`, `drop`, `map_values`, sets of every operation; `set.map` that maps two members to one value (patch 0097); `echo` of a set printing Gleam on Erlang's `Set(dict.from_list([#(1, []), ..]))` with Int members in number order (patch 0098, checked against the compiler's `echo` code, not by running Gleam). Order-dependent results are sorted first, because dict order differs (see below) |
| `dicts` | `gleam/dict` |
| `dynamic_messages` | `assert`, `let assert`, `echo` and `todo` with a message built at run time, not a literal (patch 0047) |
| `fragment_parser` | A small program: lines like `2026-03-02 #plot @anna: text` parsed into records with an optional date, tags and people, sorted by date with undated ones last, grouped by tag with `list.group`. No bug found |
| `function_values` | Mutual recursion, a generic record tree whose fields are functions, functions composed and returned, a block as a value, a `case` that returns functions |
| `flags_and_bits` | `@internal` and `@deprecated` functions, `int.bitwise_*`, the `gleam/bool` functions, `list.each`, `list.index_map`, discard patterns in tuples and lists |
| `fold_until` | `list.fold_until` with `Continue` and `Stop`, qualified and imported by name, with labels (patch 0062) |
| `floats` | `float.to_string` on whole and fractional numbers (patch 0022) |
| `float_rounding` | `float.floor` and `float.ceiling` return a `Float`; `float.round` and `float.truncate` return an `Int` (patch 0049) |
| `echo_output` | `echo` prints Gleam's text: the grey file and line header, an optional message, then the value as Gleam on Erlang shows it, for ints, floats, strings with escapes, charlists, tuples, records without labels, nested custom types, `Option`, `Result`, dicts and functions. The case compares standard error exactly (patch 0055) |
| `echo_pipeline` | `echo` as a pipeline step, with a message, and as an expression (patch 0029) |
| `everyday_records` | A generic record with an `Option` field and record update, label shorthand in a pattern (`Inc(by:)`), user functions called with labels out of order, three `use` steps with `result.try` and `result.map`, alternatives and guards on a pair of lists, string prefix patterns with a guard, a bit array, an annotated `let`; builds with no warnings (patch 0067) |
| `everyday_text` | Labelled `string.replace`, `contains`, `split`; `split_once`, padding, `slice` with negative index, `drop_start`/`drop_end`, `crop`, codepoints, `to_option`; `string_tree` case, `replace`, `split`, `is_equal`; `bit_array` results, negative-safe `slice`, base64 and upper-case base16, `compare` as `Order` (patch 0070) |
| `markup_parser` | A small markup parser: three mutually recursive functions over `string.pop_grapheme`, a recursive custom type, generic `Tree(a)` and `Stack(a)` with `map_tree`, `dict.upsert` inside `list.index_fold`, tuple field access on a call (`spans(..).0`) |
| `piped_tail_calls` | Self tail calls as the last pipeline step, `|> go(n - 1)` and `|> go(rest, _)`, 50 million rounds each (patch 0072) |
| `everyday_patterns` | String prefix patterns, alternatives, guards with `&&`, label shorthand, `Heading(..)`, `as`, list shapes, multi-subject alternatives that bind the same name, bit array headers with `version:8`, `16`, `16-little`, `signed`, `size(32)` and literals like `300:16`, nested tuple-and-list patterns, an opaque type, module constants, `let assert` (patch 0071) |
| `everyday_constants` | An opaque type in its own module, type aliases, record and list constants, a constant used again after `let Scene(title: t, ..) = opening` or a `case` on it (also one imported by name with `as`), label shorthand in patterns and constructors, `bool.guard` and `lazy_guard` with `use`, `bool.and`, `or`, `nand`, `nor`, `exclusive_or`, `exclusive_nor` (patches 0077, 0078) |
| `everyday_phantoms` | Phantom types from another module (`Text(Draft)` and `Text(Final)`, with `pub type Draft` having no constructors), a function generic over the phantom stage, lists of phantom-typed values, a two-parameter generic record with `swap` and `map_first` by record update, a hand-written `traverse` with `use` and `result.try`/`result.map`, `compose` and `twice` returning closures, `Result(List(Option(Int)), String)` (patch 0083) |
| `everyday_literals` | Integer literals with `_`, `0xFF`, `0o17`, `0b1010`; float literals with exponents; string escapes `\t`, `\"`, `\\`, `\f`, `\u{1F600}`, a combining accent, a line break typed inside a literal; labelled arguments in any order and mixed with positional ones, label shorthand in a constructor, `shift(_, by: 5)` captures, `list.fold(over:, from:, with:)`; integer division and remainder by zero and of negatives, `int.remainder`, `modulo`, `floor_divide`, `divide`, `to_base_string` and friends; `let assert ... as` with braces in the message (patch 0084) |
| `everyday_types` | Two types that hold each other directly (`Chapter` and `Scene`), a field read on a type with several variants (`fragment.id`), a generic binary tree with guards and record updates, `let assert` with a list tail, an `as` pattern then a record update on it |
| `everyday_use` | `use` with `result.try`, `bool.guard`, `list.fold` (two callback arguments), `list.map`, `list.find` and `list.each`; a function with no annotations whose types Gleam infers; a user type named `Error` beside `Result`'s `Error` |
| `everyday_nesting` | Nested record update (`Book(..book, opening: Scene(..book.opening, ...))`), `Option` of records in patterns with label shorthand and a literal field, constants built from constants and `<>`, shadowing, a function called where it is written, nested tuple patterns, `let assert` on a nested record with a list pattern, sorting by two keys |
| `large_data` | A 200,000-element list through `map`, `filter` and `fold`; 100,000 string appends by recursion and by `fold`; 100,000 `string_tree` appends (patch 0085); counting 50,000 words in a dict |
| `calculator` | A tokenizer, recursive descent parser and evaluator for a small expression language: string prefix patterns (`"+" <> rest`), alternative patterns with `as`, `use` with `result.try` and a hand-written callback, a recursive custom type, a `Dict` environment, `result.all` and `result.partition`, an error type printed with `string.inspect` |
| `everyday_machines` | A small state machine over a list of parsed beats: `case` on two subjects with a guard comparing them, record update with list prepends, `use` with `result.try` and `replace_error`, `list.sort` with `int.compare` and `order.lazy_break_tie`, `order.reverse`, `unzip`, `zip`, `window_by_2`, `sized_chunk`, `chunk`, `partition`, `key_find`, `key_set`, `find_map`, `scan`, `reduce`, `unique`, `interleave`, `order.negate`, a block as a value, `echo` of a variable used again (patch 0082). Expected output checked by hand against Gleam's rules |
| `everyday_generics` | A generic `Tree(a)` built by `list.fold` and mapped to another type, a `Rule` record that holds a function and is called as `rule.check(text)`, a user type named `Box(a)` with record update, `relabel(_, "x")` captures, `option.unwrap`, `result.all`, `list.try_map`, `result.values` (patches 0079, 0080, 0081) |
| `everyday_numbers` | Floats written as Gleam on Erlang writes them (`1000.0` is `1.0e3`, `0.00001` is `1.0e-5`, `1.0e300`) by `float.to_string`, `string.inspect` and `echo`; `float.divide(by:)` returning a `Result`; `to_precision`, `logarithm`, `exponential`, `loosely_compare`; the six bitwise `int` functions (patches 0075, 0076) |
| `everyday_collections` | `gleam/dict` and `gleam/set` with Gleam's labels (`delete(from:, delete:)`, `merge(into:, from:)`, `insert(into:, this:)`, `union(of:, and:)`, `difference(from:, minus:)` and more), `set.is_empty`, `set.each`, `dict.is_empty(dict.new())` with nothing fixing the types, sets inside records, `set.fold` inside `list.fold` with `dict.upsert` (patches 0073, 0074) |
| `everyday_helpers` | Sorting with `order.break_tie` and `order.reverse` (stable), `gleam/option` helpers, `use` with `result.try`, `result.unwrap(or:)`, `result.partition` (reversed, as in Gleam), `try_recover`, `list.map_fold`, `fold_until`, `window`, `combination_pairs`, `key_pop`, `interleave`, `strict_zip`, `try_each` (patch 0069) |
| `everyday_sets_pairs` | `gleam/set` (size, contains, intersection, union), `gleam/pair` on tuples, `order.negate`, `int.sum`, `product`, `clamp`, `modulo`, `remainder`, `floor_divide`, `power`, `/` and `%` on negatives, division by zero, `string.length` and `byte_size` on accented text (patch 0068) |
| `everyday_shapes` | Ordinary Gleam from outside Nabokov: `use x <- result.try`, `use <- bool.guard(when:, return:)`, label shorthand, opaque types, type aliases, a tuple accumulator, `<>` patterns, `let assert` (patch 0059) |
| `everyday_more` | More of it: multi-subject `case` with alternatives and guards, `dict.upsert`, `list.sort(by: int.compare)`, `order.Lt`, `list.index_map`, `result.unwrap_both`, byte patterns, `list.key_find` (patch 0060) |
| `everyday_strings` | A binary tree built with `list.fold`, `use x <- list.map`, shadowed `let`, `result.all` over parsed ints, `string.pop_grapheme`, `list.filter_map`, `list.each` (patch 0063) |
| `everyday_lists` | `list.intersperse`, `window_by_2`, `sized_chunk(into:)`, `chunk(by:)`, `repeat(times:)`, `take_while`, `find`, `count`, `transpose`, `sort` with `string.compare`, `dict.filter`, a printed dict, `string.reverse`, `int.to_base16` (patch 0065) |
| `everyday_modules` | Two modules (`shop/model` imported with types and constructors by name), record update, label shorthand, a constructor capture `Product(0, _, [])`, nested tuple destructuring, nested record patterns in a `case`, `list.unique`, a curried counter (patch 0064) |
| `everyday_floats` | Function captures (`add(1, _)`), a higher-order generic function, a record constant, `float.sum`, `split_once` with `let assert`, the `assert` statement, `partition`, `zip`, `unique` (patch 0061) |
| `enum_fields` | A field of a type with several variants: shared by all variants, or narrowed by `Cat(..) as c` (patch 0028) |
| `equality` | `==` and `!=` on custom, generic and record types |
| `ffi_port` | A Rust port called through `@external` |
| `generic_order` | Types with two and three parameters keep them in the order written: `Three(a, b, c)`, `Either(l, r)` (patch 0054) |
| `generics` | Generic functions and types |
| `imported_constructors` | Constructors imported by name, as values, in patterns and as functions |
| `int_bases` | `gleam/int` at its edges: `to_base_string` and `base_parse` with bases 1 and 37, negative numbers in base 16, `digits` and `undigits` (negative numbers, digits too large), `floor_divide`, `modulo` and `remainder` with negative and zero divisors, `/` and `%` on negatives, shifts of negative numbers |
| `chapter_timeline` | A fifth small program: chapters with word, sentence and longest-word counts, padded report rows, point-of-view groups with `dict.upsert`, gaps between days with `list.window_by_2`, `list.reduce`, and a sort with `order.break_tie` |
| `expr_parser` | A sixth small program: a tokenizer and a recursive-descent parser that evaluates integer expressions, with `use` over `result.try`, alternative list patterns with `as`, a guard in a `case` on strings, labelled shorthand in a constructor pattern, `string.inspect` of error values, and a `main` that returns a `Result` (patch 0106) |
| `text_bytes` | Bit array patterns that read text: `utf8_codepoint` at the front, in the middle and twice in a row, with guards, on bad UTF-8 (a lone lead byte, a surrogate); `bytes-size(2)` and `bytes-size(3)` pieces; building with `utf8_codepoint`; `echo` and `string.inspect` of bit arrays that are or are not valid UTF-8 (patch 0107) |
| `csv_reader` | A seventh small program: a CSV reader with quoted fields and doubled quotes, a state machine over `string.pop_grapheme` with a two-subject `case`, alternatives and a guard, `string.split_once`, `list.index_map` with `use` over `result.try`, records with an `Option` field matched by label shorthand, `result.partition`, `list.group`, errors printed with `string.inspect`, non-ASCII text and an emoji |
| `shared_fields` | Fields shared by every variant of a type (`s.name`, `f.words`), variant inference after a `case` (`Circle(..) as c -> c.radius`, `s.radius` in a `Circle(..)` arm), record update of a multi-variant type once narrowed, label shorthand in an update (`Scene(..f, title:)`), and Gleam's own unreachable-pattern warning |
| `recursive_data` | A generic binary search tree (insert with guards, an in-order fold with a function argument, depth with label shorthand and `..`), two mutually recursive types (`Block` and `Item`, through lists and an `Option`), and a JSON-like type holding a `Dict` of itself, encoded to text and printed with `echo` |
| `escape_patterns` | Escapes (`\n`, `\t`, `\"`, `\\`, `\r\n`, `\u{..}`) in string patterns, string prefix patterns, module constants and `utf8` segments of bit array patterns (patch 0108); `string.inspect` of a string full of escapes, printed again by `echo` |
| `guard_expressions` | Case guards with record field access, module constants (a record, a tuple read by index, a string), list and tuple equality, `&&`, `\|\|`, `!{ .. }`, float comparison, `%` and negative numbers; tuple index on a guard variable bound by a tuple pattern |
| `label_shorthand` | Label shorthand (`f(title:)`, `Scene(title:, chapter:)`) in calls, constructors, `let` and `case` patterns; labelled arguments given out of order; captures with labels (`between(low: 2, high: 5, value: _)`); piping into a labelled function |
| `number_formatting` | A small text report built with `string_tree` (padding, bars, percentages); `float.round` of halves, `truncate`, `floor`, `ceiling`, `to_precision`; `int.to_base16/2/36`, `digits`, `undigits`, `clamp`; parsing `-042`, `4_2`, `1.5e3` and `3`; printing `1.5e3`, `1.0e10` and `0.1 +. 0.2` |
| `use_early_returns` | `use <- bool.guard` and `bool.lazy_guard`, then `use x <- result.try` twice with `result.map_error` and `replace_error`; `use total, item <- list.fold`; closures that capture a list and a dict which are used again afterwards; returned and composed closures; record update keeps the original unchanged |
| `sort_and_group` | Sorting records with `order.break_tie`, `lazy_break_tie` and `order.reverse`; `list.group`, `dict.upsert`, `filter`, `map_values`, `fold`, `merge`, `drop`; `list.unique`, `list.max` with ties, `chunk`, `sized_chunk`, `window_by_2` |
| `generic_containers` | An opaque generic stack used with two element types; a two-parameter record and a generic variant type mapped to another type; a type alias for a dict of lists; `option.then`, `or`, `values`, `all`; `result.all`, `partition`, `values`, `flatten`, `unwrap_both`, `lazy_or`; `list.try_map`, `key_find`, `index_fold` |
| `outline_program` | A small scene outline tool in three modules (`outline/model`, `outline/parse` and main): parses lines of day, tags and text split by a bar with `use` and `result.try`, collects line errors with `result.partition`, an alternative pattern binding a shared label (`Character(name:) \| Place(name:)`), a module constant default, a stable sort into a timeline, a labelled capture as a filter, and tag counts in a dict |
| `crash_reports` | A program that ends with a failed `let assert` (patch 0110): the report on standard error matches `gleam run` byte for byte, and the exit status is 1 (the case's `expected_exit.txt`). `let assert` on a list pattern with a message, `assert`, `todo as` and `panic as` sit in branches that do not run |
| `length_prefixed` | Length-prefixed strings packed into a bit array and read back with `<<len:8, text:bytes-size(len), rest:bytes>>` (patch 0111); a size too large for what is left does not match; sizes written as `n + a - 5` and `{ 2 * 2 }` |
| `float_segments` | A record with an Int and a Float packed as `<<sensor:16, value:float>>` and read back (patch 0112); 32-bit little-endian floats, a bare `<<1.5>>`, `<<-0.25:32>>`; bytes holding an infinity or NaN do not match a float segment, as on Erlang |
| `utf16_utf32` | A string with a non-BMP character written as `utf16` and `utf32`, big and little (surrogate pairs in UTF-16), a code point as `utf16_codepoint` and `utf32_codepoint` (patch 0113); `utf16` and `utf32` string literals in patterns |
| `internal_values` | `@internal` types, constants and functions used from another module, and a `@deprecated` function (patch 0035) |
| `keyword_module` | Top-level modules named `box` and `match`, Rust keywords: a type, a constant, an imported constructor and a function from each (patch 0045) |
| `keyword_names` | Gleam names that are Rust keywords, also when a list pattern binds them (patch 0026) |
| `labelled_arguments` | Record calls with positional, labelled and mixed arguments (patch 0030) |
| `list_helpers` | Less common list, option and result helpers: `window`, `window_by_2`, `chunk`, `sized_chunk`, `scan`, `transpose`, `interleave`, the `key_*` functions, `strict_zip`, `fold_until`, `try_fold`, `map_fold`, `index_fold`, `map2`, `option.values`, `option.all`, `result.partition` (both lists reversed), `order.reverse` |
| `list_patterns` | `[x, ..rest]` and whole-list bindings |
| `list_edges` | List functions at their edges: `range` counting down, negative counts for `take`, `drop`, `split` and `repeat`, ragged `transpose` and `interleave`, `permutations` keeping duplicates, `combinations`, `unique`, `pop`, `pop_map`, `chunk`, `reduce` of an empty list, `group` putting the latest item first, `min` (patch 0096 adds `min`, `pop`, `pop_map`, `permutations`, `combinations` and `group`) |
| `math_helpers` | `int` and `float` helpers at their edges: `power` and `square_root` errors, `floor_divide`, `modulo` and `remainder` with negative numbers and zero, `digits` of a negative number, `to_base_string`, `round` of halves away from zero, `to_precision`, `logarithm`, `loosely_equals`, `order` helpers; `clamp` with the bounds the other way round (patch 0099) |
| `modules` | Imports between modules |
| `number_string_edges` | Edge cases with Gleam's own answers: division and `%` by zero give 0, `%` on negatives, `int.modulo`, `floor_divide`, `float.round(-2.5)`, `int.parse("+5")`, `float.parse("1")` is an error, negative `string.slice`, `split` and `replace` with an empty pattern (patch 0093), padding, `\u{0000}` in `echo`, a discarded tuple of Results with no rustc warning (patch 0092) |
| `modules_shared` | A generic record, a custom type, an opaque type, a type alias and constants from a submodule, used qualified and unqualified in constructors, record update, labelled patterns with guards and `let assert`. No bug found |
| `newer_syntax` | Label shorthand in record patterns, constructors and `case` (`Person(name:, age:, ..)`), `assert` with and without `as`, `let assert .. as`, blocks as values, `-{ }` and `!{ }` |
| `nested_generics` | A generic rose tree with a guard on a generic key, a recursive `Event(a)` with a `Batch` folded by the same function, `Result(Option(List(#(String, Int))), String)` taken apart by one pattern, a dict of `Result`s read with two `use result.try` steps, a two-subject case over two generic lists |
| `nested_list_patterns` | List patterns inside a tuple, an `Ok`, record fields, a list of lists and a recursive record, `as` on a list and on an element, each binding captured by a closure. No bug found |
| `nested_lists` | Lists inside `Ok(...)`, records, tuples and lists; `as` on a nested list; guards; a `Result` whose `Ok` type nothing fixes |
| `number_parsing` | `float.parse` and `int.parse` on exponents, `inf` and `NaN`, signs, leading zeros, underscores, spaces and a missing whole or decimal part, plus the largest Int; `int.base_parse` with bases 16, 2, 36 and the invalid base 1. No bug found |
| `option_result` | `Option`, `Result`, `result.try` |
| `pattern_shapes` | Hex, binary, octal, negative and `1_000` int patterns, float patterns, `Rect(w: 1, ..) as r`, field guards, list `as`, nested tuples, byte patterns, `"b" as b <> rest` |
| `recursion_shapes` | A binary search tree (insert, in-order walk with an accumulator, depth), tail recursion over a million steps, mutual recursion, Collatz, Ackermann, flattening nested lists, digits of a number |
| `recursive_types` | Types that hold themselves: directly (`Node(left: Tree, ..)`), through an `Option`, through another type (`Wrapped` and `Shape`), generically, and imported from another module; nested patterns below them, guards, `let`, field access, record update, a constructor passed as a function (patch 0051) |
| `record_update_boxed` | Record update (`Link(..c, next: End)`) and a labelled pattern with `..` on a record whose field is boxed (patch 0051) |
| `closure_arms` | A `case` (and a `True`/`False` case) whose arms return different closures, one capturing a variable, a call, or a function argument; generic and higher-order (patch 0052) |
| `pretty_printer` | A small program: a Wadler-style pretty printer (text, line, nest, concat, group) with a `fits` check and a tail-recursive layout into a `string_tree`, printing JSON-like values at three widths. No bug found |
| `pipes_and_trees` | Pipes into labelled arguments in any order and into a capture of one, the deprecated `a \|> f(b)` meaning `f(b)(a)`, functions returning functions, composition, and most of `gleam/string_tree`. No bug found |
| `pipe_from_variable` | A pipeline that starts from a variable or a record field leaves it usable afterwards (patch 0044) |
| `qualified_constructor` | `option.Some` written with its module |
| `stdlib_more` | `string.join`, `list.sort` and friends, `int.parse`, one-argument `io.debug`, `dict.update`/`map_values`/`combine`, `string_tree`, `list.flatten` |
| `stdlib_wide` | About 60 less common stdlib functions: constructor and labelled captures, `string.split_once`, `pad_start`, `capitalise`, `int.digits`, `to_base16`, `list.interleave`, `key_set`, `sized_chunk`, `scan`, `combination_pairs`, `order.reverse`, `dict.upsert`, `merge`, `drop`, `take`; nine `echo` lines of `Result` values build with no rustc warning (patch 0086) |
| `stdlib_lists` | `gleam/list`, `gleam/int` and `gleam/option` functions added in patch 0033, called with Gleam's labels, on custom types too; a `None` whose type nothing fixes (patch 0034) |
| `string_functions` | Padding edge cases, `capitalise`, `uppercase` of "straße", `split` and `split_once` edges, `crop`, `drop_start`, `drop_end`, negative `slice`, `first`, `last`, `pop_grapheme`, `inspect` of escapes, `to_option`, overlapping `replace` |
| `string_inspect` | `string.inspect` called, imported by name, in a pipeline and passed as a function; `io.debug` in a call and as a value. Standard output and error compared exactly (patch 0057) |
| `opaque_and_aliases` | An opaque generic `Stack(a)` in a submodule with a public alias `Pair(a) = #(a, a)`, a public constant and a `@deprecated` function; local aliases in signatures and an annotated `let` |
| `order_validation` | `use` with `result.try` and with a callback that guards, labelled arguments in any order, label shorthand in a constructor and a pattern, `result.partition`, function captures `add(3, _)` and `int.subtract(_, 1)`, `let assert` |
| `returned_closures` | Functions that return closures: `adder(n)` called at once, passed to `list.map`, composed and applied twice; a closure capturing a list; a capture `mul(3, _)`. A list of printable codes prints as `charlist.from_string(..)`, as Gleam's Erlang `echo` does |
| `rust_names` | Gleam names that Rust also uses: types named `Option`, `Default`, `Iterator`, `Debug`, `Rc` and `Clone` (patch 0089), a type's own constructors `Some` and `Ok` (patch 0090), functions named `drop`, `clone`, `vec` and `println`, and locals named `string`, `list` and `option` beside those modules |
| `shadowed_names` | A list-pattern variable (a Rust reference) hidden by a `let`, a tuple `let`, a closure parameter, a `use` parameter and a case pattern, of Int, Float and Bool, each then captured by a closure (patches 0100 and 0101) |
| `shortest_paths` | A small program: a graph parsed with `list.try_fold`, `use` and `result.try` into a dict of edge lists, shortest paths with a set of visited nodes, word counts sorted by count then word; a `use` callback parameter named like a list-pattern variable, captured by an inner closure (patch 0100) |
| `sorting_options` | Stable `list.sort` with `order.lazy_break_tie` and `order.negate`, `Option` helpers (`map`, `values`, `from_result`, `to_result`), `list.try_map`, `result.all`, `list.max`, a record pattern with a guard in a list pattern |
| `strings` | Escapes and string functions |
| `strings_more` | The string functions of patch 0023: `repeat`, `pad_start`, `slice` with a negative index, `split_once`, `crop` and others |
| `tail_calls` | Self tail calls run as loops: a 50,000,000-round count, a 20,000-item list walk, tail calls through `case`, blocks and `let assert`, with a shadowed, a discarded and a function argument (patch 0066) |
| `tag_index` | A small program like Nabokov's search: an index built with nested `use` folds and `dict.upsert`, sets of ids intersected per tag, an optional date range, sorting and `string_tree` rendering, counts sorted with `order.break_tie` |
| `types_in_depth` | A field shared by every variant, record update of a constant, generic records and trees, an opaque type, a phantom type parameter, a type alias, `let assert` with a list pattern. No bug found |
| `tuples_pipes` | Tuples, pipes, closures returning closures |
| `text_layout` | Word wrapping, justified lines built with `string_tree`, title case, word counts in a dict sorted by count then word, a function parameter named like a module constant (patch 0088), `string.first`, `byte_size` beside `length`, codepoints, `list.window_by_2` |
| `unicode_spaces` | `string.trim`, `trim_start` and `trim_end` remove what Erlang removes (Pattern_White_Space: next line, the two direction marks, line and paragraph separators) and keep a no-break space, the em space and the ideographic space (patch 0094); `echo` escapes DEL and U+0080 to U+009F and prints a no-break space as it is |
| `unqualified_imports` | Functions and constants imported by name (`import gleam/list.{map}`, `uppercase as up`, `import unq_helper.{limit}`), called, piped, passed as values and used in a guard (patch 0058) |
| `update_from_field` | A record update based on a field of another record or tuple (patch 0024) |

## Known gaps

These are refused, or differ from Gleam, at patch 0117. Nabokov uses none
of them.

| Gap | What happens |
|---|---|
| Bit array segments whose bit size is not a whole number of bytes or is held in a variable (such as `size(12)` or `int-size(n)`), 16-bit floats, float literals in patterns, `utf16_codepoint` and `utf32_codepoint` in patterns, and `native` | Glust stops with "not supported yet". Integer segments of 8 to 64 bits, big or little, signed or not, work since patch 0071; `utf8_codepoint` and a constant `bytes-size(n)` in patterns since patch 0107; in patterns, `bytes-size` held in an earlier variable, or `+ - *` of variables and numbers, since patch 0111; `float` segments of 64 and 32 bits since patch 0112; `utf16` and `utf32` strings and code points, and `utf16`/`utf32` string literals in patterns, since patch 0113. A 32-bit float that does not fit stops the program with a Rust panic, where Erlang raises `badarg` |
| Tuples of more than 12 elements | Glust stops with "tuples of more than 12 elements are not supported yet" since patch 0117; Gleam has no such limit. Rust compares and prints tuples of up to 12 fields. Nest a tuple or use a record |
| `echo` on a bare type parameter | Inside a generic function, a value whose type is only `a` prints as `//rust(..)`, because the function gets no way to print it |
| When a float is written with an exponent | Glust follows Erlang's `io_lib_format:fwrite_g` from memory (patch 0076). The exponent forms match a Gleam compiler snapshot; the switch point (`1000.0` is `1.0e3`, `1024.0` stays) is not checked against a real Erlang |
| `dict.group`, `list.shuffle`, `list.sample`, `int.random`, `float.random` | Not in Glust's stdlib yet. The random ones need a random source, and Glust adds no crate without its owner |
| Mutual recursion | A function calling itself in tail position runs as a loop, also as the last pipeline step (patch 0072). `even` calling `odd` calling `even` still uses one stack frame per round (the 1 GiB stack of patch 0001 still applies) |
| `==` on sets and dicts | Two sets or dicts with the same members, built in another order, are not equal under Glust (`set.from_list([1, 2]) == set.from_list([2, 1])` is `False`); in Gleam they are equal. Both are Rust vectors and `==` compares them in order. A fix changes how sets and dicts are stored, which waits on Glust's owner (G0.85, with G0.33) |
| Dict order | `dict.keys`, `dict.values`, `dict.to_list`, `dict.fold` and `dict.each` follow insertion order under Glust. Gleam on Erlang lists a dict of up to 32 keys in key order, and a larger one in hash order. Gleam promises no order, so portable code sorts the keys; printing a dict (`string.inspect`, `echo`) already uses key order |
| Crash messages | Since patch 0110 a failed `assert` or `let assert`, a `panic` or a `todo` prints Gleam's own report (`runtime error: let assert`, the message, the unmatched value, the Gleam file and line) and exits with 1, as `gleam run` does. Two differences remain: the stack trace lists only the function where the crash happened (Erlang lists the callers too), and inside an anonymous function it names the enclosing function (Erlang names the closure, such as `-main/0-fun-0-`). Other failures, such as an integer overflow, are still Rust panics with exit code 101 |
| Very large integers | Gleam's `Int` has no limit; Glust's is a 64-bit `i64`. A number past about 9.2 × 10^18 stops the program with "attempt to add with overflow" (in release builds too since patch 0102), `int.parse` of a longer number gives `Error(Nil)`, an `Int` literal that does not fit is refused by rustc, and `float.round` or `float.truncate` of a larger `Float` stops (patch 0104). Arbitrary precision needs a big-integer type, which waits on Glust's owner (G0.92) |
| Very large floats | Gleam on Erlang has no infinite `Float` and stops with `badarith`; Glust stops too since patches 0103 (operators) and 0105 (stdlib functions such as `float.power`, `float.sum` and `float.exponential`), with "float overflow: the result is too large for a Float". Before, it printed `inf`. The message text differs from Erlang's |
| Graphemes | `string.pop_grapheme` (and the other grapheme functions) split by Unicode code point, not by grapheme cluster: `"e\u{301}"` is two graphemes under Glust and one in Gleam. A real fix needs a Unicode segmentation crate, which the owner would have to name |
| Functions kept in lists, tuples or records | A record field holding a named function or a closure that captures nothing works (patches 0080, 0081). Rust rejects them when a closure takes them out again (`list.fold(fs, 0, fn(acc, f) { f(acc) })`): the closure's parameter is a `fn` pointer, which a capturing closure is not. A record of closures made by a function (`Counter(step: fn(n) { n + by })`) fails the same way See the open design question on function values |
| Glust-only names: `list.index`, `option.unwrap_or`, `option.and`, `option.value`, `result.unwrap_or`, `result.map2`, `pair.map_both`, `pair.fold`, `pair.from`, `pair.inspect`, and `dict.update` with a `Result` callback (Gleam has `dict.upsert` with an `Option`) | Work under Glust but not in Gleam; avoid them in portable code |

## Risks

- **Lists are copied.** A Gleam list is a `Vec`, and a list used again is
  cloned. A loop that rebuilds a list on each step does O(n²) work where
  Gleam on the BEAM does O(n). Nabokov met this at 50,000 artifacts and
  worked around it with native stdlib calls (G0.31; details in
  [Performance at 50,000 artifacts](../validation/performance.md)).
- **Dicts are lists of pairs.** A lookup reads the whole vector (G0.33). Fine
  for the small maps Nabokov keeps; slow for large ones.
- **Error messages.** Gleam's own parse and type errors point at the line
  (patches 0039 and 0046). Glust's own refusals ("not supported yet") now
  name the file, line and column of the exact expression or pattern
  (patches 0048 and 0053).
- **Local patches.** Nabokov depends on 116 patches that are not in Glust's
  main line yet. Until they are merged, building needs the patched Glust
  (see [Install and build](../guide/install.md)).
- **Glust-only stdlib names** compile under Glust but not under Gleam, so
  they break the promise that the same code type-checks with both.

## Needed improvements

In the order they matter to Nabokov:

1. A persistent list (shared, not copied) or reference-counted vectors, to
   remove the O(n²) cost (G0.31).
2. A hash map for `Dict` and `Set` (G0.33).
3. The remaining bit array options (dynamic sizes, floats, utf16 and utf32) and the missing stdlib functions above.
4. Function values inside lists, tuples and records.
