import gleam/bit_array
import gleam/io
import gleam/string

fn read_strings(b: BitArray) -> List(String) {
  case b {
    <<len:8, text:bytes-size(len), rest:bytes>> ->
      case bit_array.to_string(text) {
        Ok(s) -> [s, ..read_strings(rest)]
        Error(_) -> ["?"]
      }
    _ -> []
  }
}

fn encode(items: List(String)) -> BitArray {
  case items {
    [] -> <<>>
    [s, ..rest] -> {
      let bytes = bit_array.from_string(s)
      <<bit_array.byte_size(bytes):8, bytes:bits, encode(rest):bits>>
    }
  }
}

pub fn main() {
  let packed = encode(["dawn", "", "harbor"])
  echo packed
  echo read_strings(packed)
  echo read_strings(<<3, "ab":utf8>>)
  echo read_strings(<<0, 2, "ok":utf8, 255>>)
  case <<5, 0, 2, "hi":utf8, 9>> {
    <<a, _, n, text:bytes-size(n + a - 5), tail:bytes>> -> echo #(text, tail)
    _ -> echo #(<<>>, <<>>)
  }
  case <<"abcdef":utf8>> {
    <<_:bytes-size({ 2 * 2 }), last:bytes>> -> io.println(string.inspect(last))
    _ -> io.println("no")
  }
}
