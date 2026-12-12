import gleam/io
import gleam/string

fn bom_kind(b: BitArray) -> String {
  case b {
    <<"hi":utf16, _:bytes>> -> "utf16 hi"
    <<"hi":utf16-little, _:bytes>> -> "utf16 little hi"
    <<"é":utf32>> -> "utf32 e acute"
    _ -> "other"
  }
}

pub fn main() {
  let word = "añ🙂"
  echo <<word:utf16>>
  echo <<word:utf16-little>>
  echo <<word:utf32>>
  echo <<word:utf32-little>>
  let assert Ok(cp) = string.utf_codepoint(0x1F642)
  echo <<cp:utf16_codepoint, cp:utf32_codepoint-little>>
  io.println(bom_kind(<<"hi":utf16, 0>>))
  io.println(bom_kind(<<"hi":utf16-little>>))
  io.println(bom_kind(<<"é":utf32>>))
  io.println(bom_kind(<<"hi":utf8>>))
}
