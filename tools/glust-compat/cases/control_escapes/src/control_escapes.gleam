import gleam/string

pub fn main() {
  echo "bell\u{0007}esc\u{001B}del\u{007F}nel\u{0085}nbsp\u{00A0}end"
  echo "tab\tcr\rff\u{000C}nl\nq\"b\\"
  echo "e\u{301} and \u{1F600}"
  echo ["\u{0000}", "\u{001F}", "\u{009F}", "~"]
  echo #("\u{0001}", "x")
  echo string.inspect("\u{0007}")
}
