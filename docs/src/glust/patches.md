# Local Glust patches

Changes we made to Glust while building Nabokov are kept in
`patches/glust/` as `git format-patch` files. They apply in order on top of
Glust commit `cc2d642`. None has been sent to the Glust repository yet.

| Patch | What it fixes |
|---|---|
| 0001 | Type errors were hidden; generic `Clone` bounds; string escapes; list patterns; labelled variants; tuple structs; `option.Some`; Rust keywords as names; deep recursion stack; stdlib signatures |
| 0002 | Adds `result.try` |
| 0003 | Closures clone what they capture and are `move`, so a closure can return a closure; functions can return closures (`impl Fn`) |
| 0004 | New `glust test` command; `let` and `let assert` at the end of a block return their value; `panic as` with any message |
| 0005 | Missing stdlib functions; a test that keeps the Gleam and Rust halves of the stdlib in step; bit array literals as bytes; variables cloned into lists and tuples; `--path .` crate name |
| 0006 | Path dependencies from `gleam.toml` (src, ports, crate mappings); clearer import errors; type errors no longer hidden by the untyped fallback |
| 0007 | Imported constructors used by bare name (`import shapes.{Dot}`) |
| 0008 | `==` on custom types: generated types derive `PartialEq` |
| 0009 | Lists nested inside other patterns (`Ok([a])`, `[[a]]`); guarded `case` gets a final arm Rust accepts |
| 0010 | `Error(e)` whose `Ok` type nothing fixes: the unfixed side becomes `()` |
| 0011 | `io.print_error` and `io.println_error` |
| 0012 | Bit array patterns (`<<1, x, rest:bytes>>`) match as byte slices |
| 0013 | Seven gaps found by the first ordinary library: string prefix patterns, field reads and case subjects that moved values, block operands, typed constants, empty lists |
| 0014 | A closure may return a captured value more than once |
| 0015 | String constants used as values, closures that capture function parameters, the package's own module as the program entry |
| 0016 | `==` on a type parameter: generic bounds include `PartialEq` |
| 0017 | `glust build` retries deleting old build output after a passing I/O error (seen on FUSE mounts) |
| 0018 | `GLUST_BUILD_DIR` puts the generated Cargo package outside the source tree, like `CARGO_TARGET_DIR`; all repo scripts use it |
| 0019 | A variable from outside a `case` that a branch returns is cloned, so code after the `case` can still use it (was rustc E0382) |
| 0020 | `list.flatten` added to the stdlib |
| 0021 | The last expression of a nested block (`{ pair.0 }.name`, or a variable from before the block) is cloned, so the record or variable stays usable |
| 0022 | `float.to_string` keeps the point on whole numbers (`1.0`, not `1`), as in Gleam |
| 0023 | 13 Gleam string functions added to the stdlib: `repeat`, `pad_start`, `pad_end`, `drop_start`, `drop_end`, `slice`, `split_once`, `first`, `last`, `capitalise`, `append`, `to_graphemes`, `crop` (they count characters, not graphemes) |
| 0024 | A record update based on a field (`Details(..a.details, x: 1)`) borrows the field instead of moving it out |
| 0025 | Every alternative of a case clause (`[] \| ["help"] -> ...`) is rendered; before, all but the first were dropped without an error |
| 0026 | Keyword names bound by a list pattern (`[_, ref] -> ref`) stay raw identifiers in the body and in guards |
| 0027 | Generated Rust builds without style warnings (shorthand field patterns, lower-case constants, uses needed only for types, unused names in lifted list checks); 104 warnings before, 0 after |
| 0028 | A field of a type with several variants (`pet.name`, or `c.lives` after `Cat(..) as c`) is read by matching on the variant |
| 0029 | `echo` as a pipeline step (`xs \|> echo \|> f`) prints the previous step and passes it on; before it printed an empty line and returned `()` |
| 0030 | Record calls that mix positional and labelled arguments (`Point(7, label: "a", y: 8)`) keep every field |
| 0031 | A record built as a `case` subject is wrapped in parentheses, as Rust requires |
| 0032 | Constants that hold records, lists, tuples with strings, or prelude values (`True`, `Some("x")`) compile: they become functions that build the value |
| 0033 | 56 missing `gleam/list`, `gleam/int` and `gleam/option` functions, and Gleam's argument labels on the existing ones (`list.fold(over: xs, from: 0, with: f)`) |
| 0034 | A `None` whose type nothing fixes (`option.to_result(None, e)`) is written `None::<T>`; constructors passed as arguments are not cloned |
| 0035 | `@internal` types, constants and functions stay `pub`, so other modules of the package can use them |
| 0036 | `as` patterns over records and string literals, record patterns that mix positional and labelled arguments, and list-bound names that another clause binds outside a list |
| 0037 | Division and remainder by zero give zero, as in Gleam (Rust panicked or gave infinity); `<>` works in guards and in constants |
| 0038 | Gleam's own warnings are shown (unused imports, variables, deprecated calls); they were dropped, and inference used the placeholder path `module.gleam` |
| 0039 | Parse and type errors print as `gleam build` prints them (file, line, column, source, hint), not as Rust debug values with byte offsets |
| 0040 | A constructor passed as a value (`list.map(xs, kit.Pick)`, `list.map2(a, b, Named)`) compiles: its path when Rust can call it, otherwise a closure; a module alias that is a Rust keyword (`import shapes/box`) is written `r#box` |
| 0041 | A record field read as the value of a case branch (`True -> l.to`) is cloned, so the record can still be read after the `case` |
| 0042 | When type analysis and the untyped fallback both fail, the type error is shown first; the fallback's unrelated message (such as a missing constant annotation) follows as a note. Tested in `glust-cli/tests/glust_test.rs` |
| 0043 | A variable taken apart by a `let` pattern (`let #(a, b) = state`) is cloned, so `state` can still be used afterwards (was rustc E0382) |
| 0044 | A pipeline that starts from a variable or a field (`xs \|> f`, `p.items \|> f`) clones it, so it can still be used afterwards (was rustc E0382) |
| 0045 | A top-level module named after a Rust keyword (`src/box.gleam`) becomes `crate_box` in Rust, as `lib` and `main` already did; the CLI uses the code generator's naming rule instead of its own copy |
| 0046 | A syntax error (such as a function call in a case guard) is shown once, with its place in the file, instead of three times; no Glust error prints a Rust backtrace, even with `RUST_BACKTRACE` set |
| 0047 | `assert`, `let assert`, `echo` and `todo` accept a message that is any `String` expression, not only a literal (was "dynamic ... messages are not supported yet"); an `assert` message is built only when the assertion fails |
| 0048 | Glust's own refusals ("not supported yet") name the file, line and definition: `src/sized.gleam:5:1: in function `wide` of module `sized`: ...`. Tested in `glust-cli/tests/glust_test.rs` |
| 0049 | `float.floor` and `float.ceiling` return a `Float`, as in Gleam (they returned an `Int`, so `float.floor(x) == x` did not type-check). Compat case `float_rounding` |
| 0050 | A package that has `src/` compiles only `src/`, `test/` and `dev/`, as `gleam` does. A nested example project under `examples/` that used another package was compiled too and failed with "cannot resolve imports". Tested in `glust-cli/tests/glust_test.rs` |
| 0051 | A recursive custom type (one that holds itself, directly or through an `Option`, a tuple or another type of the same module) keeps that field in a `Box`, so rustc no longer fails with E0072 "recursive type has infinite size". Construction, constructor values, field access, record update and patterns (also nested, in guards and in `let`) go through the box. Lists and dicts are not boxed. Compat case `recursive_types`; unit test `recursive_fields_are_boxed` |
| 0052 | A `case` whose arms return different closures (one captures a variable, or one is a call that returns a function) no longer fails with E0308: each arm is put in an `Rc<dyn Fn>` and one closure calls it. Such a function's type parameters and function arguments get `'static`, which every Gleam value meets. Compat case `closure_arms`; unit test `a_case_of_function_type_joins_its_arms` |
| 0053 | A refusal points at the exact expression or pattern Glust could not generate (`src/sized.gleam:8:14: in function ...`), not only at the first line of its definition (patch 0048). CLI tests `a_code_generation_refusal_names_the_file_and_line` and `a_refused_pattern_names_its_own_line_and_column` |
| 0054 | A custom type with two or more parameters declares them in the order written; before they came from a hash map, so `Three(a, b, c)` could become `Three<V, U, T>` and fields got the wrong types. Test `type_parameters_keep_their_order`, compat case `generic_order` |
| 0055 | `echo` prints as Gleam does on Erlang: a grey `src/mod.gleam:LINE` header, the message, then the value in Gleam syntax (records without labels, charlists, sorted dicts). Each custom type gets an `__inspect_` function. Test `echo_prints_gleam_text`, compat case `echo_output`, which compares standard error exactly |
| 0056 | Test fix for 0055: the compile-gate tests build bare crates, which lacked the `gleam_inspect` module that every custom type's `__inspect_` function uses. They now include it |
| 0057 | `string.inspect` added, and `io.debug` prints as Gleam does, with the printer of 0055; also imported by name, in a pipeline and passed as a function. Stdlib compile-gate fixture `inspected.gleam`, compat case `string_inspect` |
| 0058 | Functions and constants imported by name (`import m.{f}`, `f as g`) get their module path; before, rustc could not find them. Compile-gate fixture `fixtures_pkg/src/unqualified.gleam`, compat case `unqualified_imports` |
| 0059 | `bool.guard` takes Gleam's labels and returns a value (`use <- bool.guard(when: x < 0, return: Error(..))`); the old two-function form is `bool.lazy_guard`, now added. Signatures as in the Gleam compiler's tests. Stdlib fixture `guards.gleam`, compat case `everyday_shapes` |
| 0060 | Gleam's labels on `result.map`, `map_error`, `try`, `dict.insert`, `get`, `fold`; new `result.unwrap_both`, `unwrap_error`, `lazy_unwrap`, `lazy_or`, `flatten`, `replace_error`, `try_recover` and `dict.upsert`, `is_empty`, `each`. Stdlib fixture `results_and_dicts.gleam`, compat case `everyday_more` |
| 0061 | `gleam/float` gains `parse`, `compare`, `min`, `max`, `clamp`, `negate`, `sum`, `product`, `power`, `square_root`, `modulo`, `loosely_equals`, with Gleam's labels and error cases. Stdlib fixture `floats.gleam`, compat case `everyday_floats` |
| 0062 | `list.fold_until` and its type `list.ContinueOrStop` (`Continue`, `Stop`). Stdlib fixture `fold_until.gleam`, compat case `fold_until` |
| 0063 | `string.pop_grapheme`, splitting off the first code point. Stdlib fixture `pop_grapheme.gleam`, compat case `everyday_strings` |
| 0064 | A function returned by a function type (`fn(Int) -> fn() -> Int`) is an `Rc<dyn Fn>`; closures of that type wrap their result in `Rc::new`; a curried named function used as a value boxes what it returns; a local function value passed to a named function is called through a closure (but not a parameter of the enclosing function, which would make a recursive call instantiate without end). Fixture `typed_curried.gleam`, compat cases `curried_functions` and `everyday_modules` |
| 0065 | `list.transpose`. Stdlib fixture `transpose.gleam`, compat case `everyday_lists` |
| 0066 | A function that calls itself in tail position runs as a loop (arguments in one tuple, a tail call refills it and continues), so deep recursion needs no stack and a list walk keeps one copy, not one per round. Fixture `typed_tail_calls.gleam`, compat case `tail_calls` |
| 0067 | A variable that only a guard reads, in a list pattern nested in another pattern, no longer makes rustc warn. Compat case `everyday_records` |
| 0068 | `gleam/pair` works on 2-tuples as in Gleam (it had its own `Pair` record type); `map_first` and `map_second` take `of:` and `with:`. Stdlib fixture `pairs.gleam`, compat case `everyday_sets_pairs` |
| 0069 | Adds `list.map_fold`, `window`, `combination_pairs`, `key_pop`, `interleave`, `strict_zip`, `try_each`; `order.break_tie`, `lazy_break_tie`, `reverse`; `result.partition`; the `or` label on `result.unwrap` and `unwrap_error`. Signatures from memory. Stdlib fixture `everyday_helpers.gleam`, compat case `everyday_helpers` |
| 0070 | Gleam's labels on `string.replace`, `contains`, `split`; codepoint functions and a `UtfCodepoint` type (an integer, as on Erlang); `string.to_option`; six `string_tree` functions; `bit_array` decoders and `slice` return `Result`, `compare` returns `Order`; base64 padding and upper-case base16. From memory. Stdlib fixture `text_and_bytes.gleam`, compat case `everyday_text` |
| 0071 | Integer bit array segments of 8 to 64 bits: `x:16`, `size(32)`, `unit`, `little`, `signed`, in values and patterns. Unit test, compile-gate fixture `typed_bit_sizes.gleam`, compat case `everyday_patterns` |
| 0072 | A self call that ends a pipeline (`|> go(n - 1)` or `|> go(rest, _)`) becomes a loop jump too. Two unit tests, compile-gate fixture `typed_tail_calls.gleam`, compat case `piped_tail_calls` |
| 0073 | Gleam's labels on `dict.delete`, `drop`, `take`, `filter`, `merge` and on most `set` functions; adds `set.is_empty` and `set.each`. From memory. Stdlib fixture `dicts_and_sets.gleam` |
| 0074 | A call whose result type has a part nothing fixes (`dict.new()` passed straight to `dict.is_empty`) is named with `std::convert::identity::<T>`, free parts as `()`. Unit test, fixture `dicts_and_sets.gleam`, compat case `everyday_collections` |
| 0075 | `float.divide(a, by: b)` returns `Result(Float, Nil)`, an error for zero, as in Gleam. Adds `float.to_precision`, `logarithm`, `exponential`, `loosely_compare` and the six bitwise `int` functions. Signatures from memory. Fixture `numbers.gleam`, compat case `everyday_numbers` |
| 0076 | Floats are written as Gleam on Erlang writes them (`io_lib_format:fwrite_g`): `1000.0` is `1.0e3`, `0.00001` is `1.0e-5`, and `float.to_string(1.0e300)` is `1.0e300`, not `1e300`. The switch rule is from memory of OTP. Unit test, compat case `everyday_numbers` |
| 0077 | A module constant used again after a pattern matched it (`let Scene(..) = opening`, then `opening.words`) stays the constant (`opening()`). Gleam's variant inference turns it into a local variable, which Glust wrote as a bare name. Unit test, fixture `typed_narrowed_constants.gleam`, compat case `everyday_constants` |
| 0078 | Adds `bool.and`, `or`, `nor`, `nand`, `exclusive_or`, `exclusive_nor`. Signatures from memory. Fixture `bools.gleam`, compat case `everyday_constants` |
| 0079 | A user type named `Box`, `Vec`, `Option`, `Result` or `String` no longer hides Rust's own: boxing always writes `std::boxed::Box`, and the built-in types are written with their full `std::` path when the module defines a type of the same name. Two unit tests, fixtures `typed_named_box.gleam` and `typed_named_vec.gleam`, compat case `everyday_generics` |
| 0080 | A function kept in a field is called through parentheses: `rule.check(text)` is `(rule.check)(text)` in Rust, and `pair.0(pair.1)` is `(pair.0)(pair.1)`. Unit test, fixture `typed_field_functions.gleam`, compat case `everyday_generics` |
| 0081 | A type with a function field carries `#[allow(unpredictable_function_pointer_comparisons)]`, so its derived `==` builds without the rustc warning, as `==` does in Gleam. Unit test |
| 0082 | A variable or field printed by `echo` and used again (`echo names`, then `list.length(names)`) is cloned, as a call argument is, instead of moved into the echo. Unit test, fixture `typed_echo_reuse.gleam`, compat case `everyday_machines` |
| 0083 | Phantom type parameters (used by no field, as `stage` in `type Text(stage) { Text(body: String) }`) are dropped from the Rust types: `Text(Draft)` is `Text`. Type definitions, inspect functions, types from other modules and a function's generics all skip them. A parameter used only by the type's own recursive field (`type Chain(a) { Chain(next: Result(Chain(a), Nil)) }`) is phantom too. Unit test, fixture `typed_phantom_types.gleam`, compat case `everyday_phantoms` |
| 0084 | String literals keep what Gleam means: a line break typed inside a literal is written `\n` (it gained the emitter's indentation before), Gleam's `\f` is written `\u{0C}` (Rust has no `\f`), and a `let assert ... as "..."` message is a `panic!` argument, so `{n}` in it is text. Unit test, fixture `typed_string_literals.gleam`, compat case `everyday_literals` |
| 0085 | `string_tree` is a shared tree of pieces (as Erlang's iodata is), so passing a tree on copies one pointer and `append` makes one node. Before, each append in a loop copied every piece so far: 100,000 appends took minutes, now milliseconds. Stdlib test, compat case `large_data` |
| 0086 | A statement that drops a `Result` is warned about once, by Gleam. rustc warned a second time, pointing into the generated `.rs` file; a function whose body drops a `Result` now turns that rustc warning off. Unit test, compat case `stdlib_wide` |
| 0087 | An unused variable is warned about once, by Gleam. `lib.rs` declares each generated Gleam module with `#[allow(unused_variables)]`, as Gleam's own Erlang output turns the Erlang warning off (`nowarn_unused_vars`). After 0086 and 0087, no compat case gets a rustc warning. CLI test, compat case `branch_results` |
| 0088 | A local variable may take a module constant's name, as Gleam allows (`fn words(text: String)` beside `const text`). A Rust `const` takes part in patterns, so the parameter compared against the constant and the code did not compile. String and Int constants are now `CONST_TEXT` in Rust (never a Gleam variable or type name); constants written as functions keep their names. Unit test, gate fixture and package fixture, compat case `text_layout` |
| 0089 | A Gleam type may be named `Clone`, `PartialEq` or `Fn`, as Gleam allows. The generated code used these names for Rust's traits in generic bounds and boxed functions, so the module's own type hid the trait. Glust now writes the full path (`std::clone::Clone`, `std::cmp::PartialEq`, `std::ops::Fn`) when the module defines a type with that name. Unit test and gate fixture, compat case `rust_names` |
| 0090 | A module's own constructor may be named `Ok`, `Error`, `Some` or `None`, as Gleam allows (`type Answer { Yes No Some Ok }`). Glust mapped every constructor with those names to Rust's `Result` and `Option`. It now maps them only when the built type is Gleam's `Result` or `Option` (or `Bool` and `Nil`), and the module's own constructors come first. Unit test and gate fixture, compat case `rust_names` |
| 0091 | A build stops when type analysis fails, as `gleam build` does. The untyped Milestone 1 pipeline used to take over after any type error; it does not type-check, so it built programs Gleam rejects (`half(off: 10)` for `fn half(of n: Int)`) and left Gleam's error in a log line. It now runs only when `GLUST_UNTYPED_FALLBACK=1` asks for it. CLI test |
| 0092 | A discarded tuple that holds a `Result` (`echo #(int.parse(a), int.parse(b))` as a statement) gets no rustc warning. rustc looks inside tuples and warned once per element, where Gleam says nothing. Unit test, compat case `number_string_edges` |
| 0093 | `string.replace` and `string_tree.replace` with an empty pattern leave the string as it is, as on Erlang (`string:split` returns the whole string for an empty pattern). Rust's `str::replace` put the replacement between every character, which is the JavaScript answer. Stdlib unit tests, compat case `number_string_edges` |
| 0094 | `string.trim`, `trim_start` and `trim_end` remove the characters Erlang's `string:trim` removes (Unicode's Pattern_White_Space). Rust's `str::trim` also removed a no-break space, the em space and the ideographic space, and kept the left-to-right and right-to-left marks. Stdlib unit test, compat case `unicode_spaces` |
| 0095 | Test only: the stdlib interface test fails when a function on its Rust-only list is also declared in Gleam. `int.power`, `int.digits` and `int.undigits` had been declared since patch 0033 but were still listed as hidden, with a note that their signatures differ |
| 0096 | Adds `list.min`, `list.pop`, `list.pop_map`, `list.permutations`, `list.combinations` and `list.group`, which were missing, so a program using them did not build. Each keeps Gleam's order: `min` keeps the first of equal items, `pop` keeps the order of the rest, `group` puts the latest item first. Stdlib unit tests, compat case `list_edges` |
| 0097 | `set.map` could return a set holding one member twice when two members mapped to the same value, so `size`, `to_list` and `fold` were wrong. The Glust-only `dict.flip` had the same problem with two keys sharing a value. Both now build their result with `from_list`. Stdlib unit tests (fail before), compat case `dict_set_edges` |
| 0098 | `echo` of a set prints as Gleam on Erlang does: a Gleam set is the record `Set(dict: Dict(member, Token))` with the token `[]`, so it prints `Set(dict.from_list([#(1, []), #(2, [])]))`. Glust printed `set.from_list([1, 2])` and sorted Int members as text, so `10` came before `2`. Stdlib unit test (fails before), compat case `dict_set_edges` |
| 0099 | `int.clamp` and `float.clamp` swap the bounds when they come the other way round, as current Gleam does, so `int.clamp(5, min: 10, max: 0)` is `5`. Glust returned `0`. Written from memory of gleam_stdlib's `clamp`, which this machine cannot download. Stdlib unit tests (fail before), compat case `math_helpers` |
| 0100 | A closure parameter hides a list-pattern variable of the same name. In `[from, to, cost] -> { use cost <- result.try(..) ... }` an inner closure captured the `Int` parameter `cost` but dereferenced it as if it were the pattern's reference, and rustc failed with E0614. Codegen unit test (fails before), compat case `shortest_paths` |
| 0101 | A `let` or `let assert` binding hides a list-pattern variable of the same name, as case clauses already did. After `[a, b] -> { let a = a * 10 ... }` a closure capturing the owned `Int` `a` dereferenced it as the pattern's reference (rustc E0614). Codegen unit test (fails before), compat case `shadowed_names` |
| 0102 | Release builds keep Rust's integer overflow check. Gleam's `Int` has no limit and Glust's is 64 bits; past the limit a debug build stopped but a release build wrapped around to a wrong number (`max + 1` printed `-9223372036854775808`). The generated `Cargo.toml` now sets `overflow-checks = true` for release. CLI test builds a release program and runs it (fails before) |
| 0103 | Float arithmetic stops on a result too large to represent. Gleam on Erlang has no infinite `Float` (`1.0e308 *. 10.0` raises `badarith`); the generated Rust gave `inf` and went on. `+.`, `-.`, `*.` and `/.` now check that the result is finite and panic with "float overflow". CLI test builds and runs a program (fails before) |
| 0104 | `float.round` and `float.truncate` stop past the `Int` limit instead of quietly giving it (`float.truncate(1.0e20)` gave `9223372036854775807`; Gleam gives `100000000000000000000`). Stdlib unit tests (fail before) |

Apply them with:

```sh
git -C path/to/glust am path/to/nabokov/patches/glust/*.patch
```
