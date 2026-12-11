pub type Outline {
  Part(title: String, body: Outline)
  End
}

pub fn titles(o: Outline) -> List(String) {
  case o {
    Part(t, rest) -> [t, ..titles(rest)]
    End -> []
  }
}
