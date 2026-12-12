import gleam/string

pub fn main() -> Nil {
  echo string.trim("\u{00A0}nbsp\u{00A0}")
  echo string.trim("\u{2003}em\u{3000}")
  echo string.trim(" \t\n\r\u{000B}\u{000C}plain\u{0085}\u{2028}\u{2029} ")
  echo string.trim_start("\u{200E}lrm")
  echo string.trim_end("x\u{00A0}")
  echo "del\u{007F} nel\u{0085} nbsp\u{00A0} crlf\r\n"
  Nil
}
