import gleam/bit_array
import gleam/int
import gleam/io
import gleam/list
import gleam/order
import gleam/string
import gleam/string_tree

pub fn main() {
  let line = "  The storm, the letter, the dawn.  "
  io.println(string.replace(in: line, each: "the", with: "a"))
  io.println(string.inspect(string.contains(does: line, contain: "letter")))
  io.println(string.inspect(string.split(string.trim(line), on: ", ")))
  io.println(string.inspect(string.split_once("key=value=x", on: "=")))
  io.println(string.pad_start("7", to: 3, with: "0") <> "|" <> string.pad_end("ab", to: 5, with: "."))
  io.println(string.slice(from: "manuscript", at_index: 3, length: 4))
  io.println(string.slice(from: "manuscript", at_index: -6, length: 3))
  io.println(string.drop_start(from: "chapter-12", up_to: 8) <> " " <> string.drop_end(from: "draft.md", up_to: 3))
  io.println(string.capitalise("hELLO") <> " " <> string.reverse("stressed"))
  io.println(string.crop(from: "The end of it", before: "end"))
  io.println(string.inspect(string.to_utf_codepoints("hé") |> list.map(string.utf_codepoint_to_int)))
  io.println(string.inspect(string.to_option("")) <> " " <> string.inspect(string.to_option("x")))
  // string trees
  let tree =
    string_tree.from_strings(["Hello", ", "])
    |> string_tree.append("World")
    |> string_tree.prepend(">> ")
  io.println(string_tree.to_string(tree))
  io.println(string_tree.to_string(string_tree.uppercase(tree)))
  io.println(string_tree.to_string(string_tree.replace(in: tree, each: "l", with: "L")))
  io.println(string.inspect(list.map(string_tree.split(tree, on: ", "), string_tree.to_string)))
  io.println(string.inspect(string_tree.is_equal(string_tree.from_string("ab"), string_tree.from_strings(["a", "b"]))))
  io.println(int.to_string(string_tree.byte_size(tree)))
  // bit arrays
  let bits = bit_array.from_string("héllo")
  io.println(int.to_string(bit_array.byte_size(bits)))
  io.println(string.inspect(bit_array.to_string(bits)))
  io.println(string.inspect(bit_array.to_string(<<255>>)))
  io.println(string.inspect(bit_array.slice(from: bits, at: 1, take: 2)))
  io.println(string.inspect(bit_array.slice(from: bits, at: 5, take: 9)))
  io.println(bit_array.base64_encode(<<"hi?":utf8>>, True))
  io.println(string.inspect(bit_array.base64_decode("aGk/")))
  io.println(string.inspect(bit_array.base64_decode("%%")))
  io.println(bit_array.base16_encode(<<1, 171>>))
  io.println(string.inspect(bit_array.base16_decode("01ab")))
  io.println(string.inspect(bit_array.compare(<<1, 2>>, with: <<1, 3>>) == order.Lt))
}
