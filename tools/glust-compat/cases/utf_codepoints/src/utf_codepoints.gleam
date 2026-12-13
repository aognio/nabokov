import gleam/bit_array
import gleam/int
import gleam/io
import gleam/list
import gleam/string

// G0.18: `utf16_codepoint` and `utf32_codepoint` segments in patterns.
// UTF-16 reads a surrogate pair as one code point; a lone surrogate, a
// value past U+10FFFF or too few bytes do not match.

fn utf16_chars(bits: BitArray, found: List(String)) -> List(String) {
  case bits {
    <<c:utf16_codepoint, rest:bytes>> ->
      utf16_chars(rest, [string.from_utf_codepoints([c]), ..found])
    <<>> -> found
    _ -> ["(bad)", ..found]
  }
}

fn first32(bits: BitArray) -> String {
  case bits {
    <<c:utf32_codepoint, rest:bytes>> ->
      int.to_string(string.utf_codepoint_to_int(c))
      <> " then "
      <> int.to_string(bit_array.byte_size(rest))
      <> " bytes"
    _ -> "no match"
  }
}

fn little16(bits: BitArray) -> String {
  case bits {
    <<_tag, c:utf16_codepoint-little, _:bytes>> ->
      int.to_string(string.utf_codepoint_to_int(c))
    _ -> "no match"
  }
}

pub fn main() {
  let read = fn(bits) { string.join(list.reverse(utf16_chars(bits, [])), "|") }
  io.println(read(<<"Lolita":utf16>>))
  io.println(read(<<"é😀x":utf16>>))
  io.println(read(<<0xD8, 0x3D, 0x00, 0x41>>))
  io.println(read(<<0, 65, 7>>))
  io.println(first32(<<"ñ!":utf32>>))
  io.println(first32(<<0, 17, 0, 0>>))
  io.println(first32(<<0, 0, 0xD8, 0>>))
  io.println(first32(<<0, 0, 1>>))
  io.println(little16(<<9, "€":utf16-little>>))
  io.println(little16(<<9, 0xAC>>))
}
