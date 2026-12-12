import gleam/bit_array
import gleam/int
import gleam/io
import gleam/list
import gleam/string

fn first_char(b: BitArray) -> String {
  case b {
    <<c:utf8_codepoint, _:bytes>> -> string.from_utf_codepoints([c])
    _ -> "?"
  }
}

fn codepoints(b: BitArray, acc: List(Int)) -> List(Int) {
  case b {
    <<c:utf8_codepoint, rest:bytes>> ->
      codepoints(rest, [string.utf_codepoint_to_int(c), ..acc])
    _ -> list.reverse(acc)
  }
}

fn header(b: BitArray) -> String {
  case b {
    <<"NOV":utf8, tag:bytes-size(2), rest:bytes>> ->
      "tag "
      <> string.inspect(bit_array.to_string(tag))
      <> ", "
      <> int.to_string(bit_array.byte_size(rest))
      <> " bytes left"
    <<magic:bytes-size(3), _:bytes>> -> "unknown " <> string.inspect(magic)
    _ -> "too short"
  }
}

fn pairs(b: BitArray) -> List(#(Int, Int)) {
  case b {
    <<a, b, rest:bytes>> -> [#(a, b), ..pairs(rest)]
    <<_>> -> [#(-1, -1)]
    _ -> []
  }
}

fn middle(b: BitArray) -> String {
  case b {
    <<1, c:utf8_codepoint, d:utf8_codepoint, 2>> ->
      "two " <> string.from_utf_codepoints([c, d])
    <<1, c:utf8_codepoint, 2>> if c == c -> "one " <> string.from_utf_codepoints([c])
    <<0, _:utf8_codepoint, rest:bytes>> -> "skip, " <> string.inspect(rest)
    _ -> "no match"
  }
}

fn is_letter_a(b: BitArray) -> Bool {
  case b {
    <<c:utf8_codepoint, _:bytes>> if c == c -> string.utf_codepoint_to_int(c) == 97
    _ -> False
  }
}

pub fn main() {
  io.println(first_char(<<"ñandú":utf8>>))
  io.println(first_char(<<>>))
  echo codepoints(<<"aé€😀":utf8>>, [])
  io.println(header(<<"NOVab12345":utf8>>))
  io.println(header(<<"XYZW":utf8>>))
  io.println(header(<<1, 2>>))
  echo pairs(<<1, 2, 3, 4, 5>>)
  let joined = <<"ab":utf8, <<0, 255>>:bits, "c":utf8>>
  echo joined
  echo bit_array.byte_size(joined)
  echo bit_array.concat([<<1>>, <<>>, <<2, 3>>])
  echo bit_array.append(<<1>>, <<2>>) == <<1, 2>>
  echo <<1, 2>> == <<1, 2, 0>>
  echo bit_array.slice(<<"hello":utf8>>, 1, 3) |> echo
  echo <<"€":utf8>>
  io.println(first_char(<<255, 97>>))
  io.println(first_char(<<0xC3>>))
  io.println(first_char(<<0xED, 0xA0, 0x80>>))
  io.println(middle(<<1, "é":utf8, 2>>))
  io.println(middle(<<1, "a€":utf8, 2>>))
  io.println(middle(<<0, "😀x":utf8>>))
  io.println(middle(<<1, 2>>))
  echo is_letter_a(<<"abc":utf8>>)
  echo is_letter_a(<<"bc":utf8>>)
  let assert Ok(cp) = string.utf_codepoint(233)
  echo <<cp:utf8_codepoint, "!":utf8>>
  echo bit_array.byte_size(<<cp:utf8_codepoint>>)
}
