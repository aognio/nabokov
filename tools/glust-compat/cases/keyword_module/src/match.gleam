pub fn pick(a: Int, b: Int) -> Int {
  case a > b {
    True -> a
    False -> b
  }
}
