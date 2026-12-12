import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result
import gleam/string

pub fn main() -> Nil {
  let hi = bit_array.from_string("hi")
  echo #(bit_array.base64_encode(hi, True), bit_array.base64_encode(hi, False), bit_array.base64_encode(<<>>, True))
  echo #(bit_array.base64_decode("aGk"), bit_array.base64_decode("a"), bit_array.base64_decode("!!"), bit_array.base64_decode(""))
  echo #(bit_array.base64_url_encode(<<255, 254>>, False), bit_array.base64_url_decode("__4"))
  echo #(bit_array.base16_encode(<<171, 205>>), bit_array.base16_decode("abcd"), bit_array.base16_decode("abc"), bit_array.base16_decode("zz"))
  echo #(bit_array.slice(<<1, 2, 3>>, 1, 2), bit_array.slice(<<1, 2, 3>>, 2, -1), bit_array.slice(<<1, 2, 3>>, 1, 5), bit_array.slice(<<1, 2, 3>>, 3, 0))
  echo #(bit_array.to_string(<<255>>), bit_array.is_utf8(bit_array.from_string("é")), bit_array.byte_size(bit_array.from_string("é")))
  echo #(bit_array.inspect(<<1, 2>>), bit_array.inspect(<<>>), bit_array.compare(<<1, 2>>, <<1, 3>>), bit_array.compare(<<1>>, <<1, 0>>))
  echo #(bit_array.starts_with(<<1, 2, 3>>, <<1, 2>>), bit_array.concat([<<1>>, <<>>, <<2, 3>>]), bit_array.append(<<1>>, <<2>>))
  echo #(<<1, 2>> == <<1, 2>>, bit_array.bit_size(<<1, 2>>))
  let words = ["b", "a", "c"]
  echo result.all(list.map(["1", "2", "x"], int.parse))
  echo result.values([Ok(1), Error("e"), Ok(3)])
  echo #(result.try_recover(Error(1), fn(e) { Ok(e + 1) }), result.lazy_or(Error(1), fn() { Ok(2) }), result.unwrap_error(Ok(1), 0))
  echo #(result.replace_error(Error(1), "x"), result.flatten(Ok(Ok(1))), result.partition([Ok(1), Error("a"), Ok(2), Error("b")]))
  echo #(string.join(list.sort(words, string.compare), ","), string.inspect(bit_array.from_string("hi")), string.inspect(<<200>>))
  Nil
}
