// Standard library functions that no other case used (found 2026-12-14 by
// listing every pub fn in Glust's gleam_stdlib and searching the cases).
import gleam/bit_array
import gleam/bytes_tree
import gleam/float
import gleam/function
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleam/string_tree

pub fn main() {
  // list.wrap
  io.println(string.inspect(list.wrap(3)))
  io.println(string.inspect(list.wrap([1, 2])))

  // bytes_tree
  let tree =
    bytes_tree.from_bit_array(<<1, 2>>)
    |> bytes_tree.append_tree(bytes_tree.from_string("ab"))
    |> bytes_tree.prepend_tree(bytes_tree.from_bit_array(<<0>>))
  io.println(bit_array.inspect(bytes_tree.to_bit_array(tree)))
  io.println(int.to_string(bytes_tree.byte_size(tree)))
  io.println(int.to_string(bytes_tree.byte_size(bytes_tree.new())))
  let more =
    bytes_tree.concat([bytes_tree.from_string("x"), bytes_tree.concat_bit_arrays([<<1>>, <<2, 3>>])])
    |> bytes_tree.append_string("é")
    |> bytes_tree.prepend_string("<")
    |> bytes_tree.append_tree(bytes_tree.from_string_tree(string_tree.from_strings(["y", "z"])))
  io.println(bit_array.inspect(bytes_tree.to_bit_array(more)))
  io.println(bit_array.inspect(bytes_tree.to_bit_array(bytes_tree.concat([]))))

  // bit_array.pad_to_bytes on whole bytes changes nothing
  io.println(bit_array.inspect(bit_array.pad_to_bytes(<<7, 8>>)))

  // float arithmetic as functions
  io.println(float.to_string(float.add(1.5, 2.25)))
  io.println(float.to_string(float.subtract(1.5, 2.25)))
  io.println(float.to_string(float.multiply(1.5, 2.0)))
  io.println(float.to_string(list.fold([1.0, 2.0, 3.5], 0.0, float.add)))

  // function.tap runs the side and gives the value back
  let x = function.tap(41, fn(n) { io.println("tapped " <> int.to_string(n)) })
  io.println(int.to_string(x + 1))

  // option.flatten and option.lazy_or
  io.println(string.inspect(option.flatten(Some(Some(1)))))
  io.println(string.inspect(option.flatten(Some(None))))
  io.println(string.inspect(option.flatten(None)))
  io.println(string.inspect(option.lazy_or(None, fn() { Some(2) })))
  io.println(string.inspect(option.lazy_or(Some(1), fn() { panic as "not called" })))

  // pair.map_second
  io.println(string.inspect(pair.map_second(#("a", 2), fn(n) { n * 10 })))

  // result.is_ok
  io.println(string.inspect(#(result.is_ok(Ok(1)), result.is_ok(Error(Nil)))))

  // string_tree.prepend_tree and concat
  let st =
    string_tree.concat([string_tree.from_string("b"), string_tree.from_string("c")])
    |> string_tree.prepend_tree(string_tree.from_string("a"))
  io.println(string_tree.to_string(st))
  io.println(string_tree.to_string(string_tree.concat([])) <> "|")

  // io.print_error goes to standard error
  io.print_error("to stderr\n")
  io.println("done")
}
