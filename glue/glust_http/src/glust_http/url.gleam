//// Small URL helpers for request paths and queries, written in Gleam.
////
//// The rules are RFC 3986's: `encode` leaves only the unreserved characters
//// (`A-Z a-z 0-9 - . _ ~`) as they are and writes every other byte of the
//// UTF-8 text as `%XX` with upper-case hex. `decode` turns every `%XX` back
//// and fails on a broken escape or on bytes that are not UTF-8. These are
//// not `gleam/uri`, which Glust does not have yet (task G0.101).

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/string

/// `"Sea & Sky"` -> `"Sea%20%26%20Sky"`.
pub fn encode(text: String) -> String {
  encode_bytes(<<text:utf8>>, [])
}

fn encode_bytes(bytes: BitArray, acc: List(String)) -> String {
  case bytes {
    <<byte, rest:bytes>> ->
      case is_unreserved(byte) {
        True -> {
          let assert Ok(char) = bit_array.to_string(<<byte>>)
          encode_bytes(rest, [char, ..acc])
        }
        False -> encode_bytes(rest, [hex(byte), ..acc])
      }
    _ -> string.concat(list.reverse(acc))
  }
}

fn is_unreserved(byte: Int) -> Bool {
  { byte >= 0x41 && byte <= 0x5A }
  || { byte >= 0x61 && byte <= 0x7A }
  || { byte >= 0x30 && byte <= 0x39 }
  || byte == 0x2D
  || byte == 0x2E
  || byte == 0x5F
  || byte == 0x7E
}

fn hex(byte: Int) -> String {
  let digits = string.uppercase(int.to_base16(byte))
  case string.length(digits) {
    1 -> "%0" <> digits
    _ -> "%" <> digits
  }
}

/// `"Sea%20%26%20Sky"` -> `Ok("Sea & Sky")`. `+` stays `+`.
pub fn decode(text: String) -> Result(String, Nil) {
  decode_bytes(<<text:utf8>>, <<>>)
}

fn decode_bytes(bytes: BitArray, acc: BitArray) -> Result(String, Nil) {
  case bytes {
    <<"%":utf8, high, low, rest:bytes>> ->
      case digit(high), digit(low) {
        Ok(h), Ok(l) -> decode_bytes(rest, <<acc:bits, { h * 16 + l }>>)
        _, _ -> Error(Nil)
      }
    <<"%":utf8, _:bytes>> -> Error(Nil)
    <<byte, rest:bytes>> -> decode_bytes(rest, <<acc:bits, byte>>)
    _ -> bit_array.to_string(acc)
  }
}

fn digit(byte: Int) -> Result(Int, Nil) {
  case byte {
    _ if byte >= 0x30 && byte <= 0x39 -> Ok(byte - 0x30)
    _ if byte >= 0x41 && byte <= 0x46 -> Ok(byte - 0x41 + 10)
    _ if byte >= 0x61 && byte <= 0x66 -> Ok(byte - 0x61 + 10)
    _ -> Error(Nil)
  }
}

/// The decoded parts of a path: `"/projects/My%20Book/"` ->
/// `Ok(["projects", "My Book"])`. Empty parts are dropped.
pub fn path_segments(path: String) -> Result(List(String), Nil) {
  string.split(path, "/")
  |> list.filter(fn(part) { part != "" })
  |> list.try_map(decode)
}

/// A query string as pairs, as HTML forms send it: `+` is a space.
/// `"tag=sea&name=Vera+N&flag"` -> `Ok([#("tag", "sea"), #("name", "Vera N"),
/// #("flag", "")])`.
pub fn parse_query(query: String) -> Result(List(#(String, String)), Nil) {
  string.split(query, "&")
  |> list.filter(fn(part) { part != "" })
  |> list.try_map(fn(part) {
    let #(key, value) = case string.split_once(part, "=") {
      Ok(pair) -> pair
      Error(Nil) -> #(part, "")
    }
    case decode(plus_to_space(key)), decode(plus_to_space(value)) {
      Ok(k), Ok(v) -> Ok(#(k, v))
      _, _ -> Error(Nil)
    }
  })
}

fn plus_to_space(text: String) -> String {
  string.replace(text, "+", " ")
}

/// Pairs as a query string, each part encoded: `[#("q", "a b&c")]` ->
/// `"q=a%20b%26c"`.
pub fn query_to_string(pairs: List(#(String, String))) -> String {
  pairs
  |> list.map(fn(pair) { encode(pair.0) <> "=" <> encode(pair.1) })
  |> string.join("&")
}

/// Text made safe to put inside HTML, in an element or a quoted attribute.
pub fn escape_html(text: String) -> String {
  text
  |> string.replace("&", "&amp;")
  |> string.replace("<", "&lt;")
  |> string.replace(">", "&gt;")
  |> string.replace("\"", "&quot;")
  |> string.replace("'", "&#39;")
}
