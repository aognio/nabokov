import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Mark {
  Heading(level: Int, text: String)
  Note(String)
  Blank
}

pub opaque type WordCount {
  WordCount(Int)
}

const default_heading = Heading(level: 1, text: "Untitled")

const tags = ["draft", "canon"]

pub fn count(n: Int) -> WordCount {
  WordCount(int.max(n, 0))
}

pub fn words(c: WordCount) -> Int {
  let WordCount(n) = c
  n
}

fn classify(line: String) -> Mark {
  case line {
    "### " <> rest -> Heading(3, rest)
    "## " <> rest -> Heading(2, rest)
    "# " <> rest -> Heading(1, rest)
    "" | " " -> Blank
    "> " <> quote -> Note(string.trim(quote))
    other -> Note(other)
  }
}

fn describe(mark: Mark) -> String {
  case mark {
    Heading(level, text) if level > 1 && text != "" -> "sub " <> text
    Heading(level: 1, text:) -> "top " <> text
    Heading(..) -> "empty heading"
    Note(text) if text == "TODO" -> "todo"
    Note(_) as n -> string.inspect(n)
    Blank -> "blank"
  }
}

fn shape(items: List(Int)) -> String {
  case items {
    [] -> "none"
    [x] -> "one " <> int.to_string(x)
    [x, y] if x == y -> "pair of same"
    [first, _, ..rest] -> "starts " <> int.to_string(first) <> " then " <> int.to_string(list.length(rest)) <> " more"
  }
}

fn both(a: Result(Int, String), b: Result(Int, String)) -> String {
  case a, b {
    Ok(x), Ok(y) -> int.to_string(x + y)
    Error(e), Ok(_) | Ok(_), Error(e) -> "one failed: " <> e
    Error(e1), Error(e2) -> e1 <> "+" <> e2
  }
}

fn header(bits: BitArray) -> String {
  case bits {
    <<"NOV", version:8, rest:bytes>> -> "nov v" <> int.to_string(version) <> " +" <> int.to_string(bit_array_size(rest))
    <<first:8, _:bytes>> -> "byte " <> int.to_string(first)
    _ -> "empty"
  }
}

fn bit_array_size(bits: BitArray) -> Int {
  case bits {
    <<_:8, rest:bytes>> -> 1 + bit_array_size(rest)
    _ -> 0
  }
}

fn nested(x: #(Int, List(#(String, Int)))) -> String {
  case x {
    #(0, []) -> "zero empty"
    #(n, [#(name, score), ..]) if score >= n -> name <> " wins"
    #(_, [_, ..]) -> "no winner"
    #(_, []) -> "nobody"
  }
}

pub fn main() {
  ["# Book", "## Part one", "### ", "", "> a note ", "TODO", "plain"]
  |> list.map(classify)
  |> list.map(describe)
  |> list.each(io.println)
  io.println(describe(default_heading))
  io.println(string.join(tags, "/"))
  io.println(int.to_string(words(count(-5))) <> " " <> int.to_string(words(count(250))))
  list.each([[], [7], [2, 2], [1, 2, 3, 4]], fn(l) { io.println(shape(l)) })
  io.println(both(Ok(1), Ok(2)))
  io.println(both(Ok(1), Error("b")))
  io.println(both(Error("a"), Ok(2)))
  io.println(both(Error("a"), Error("b")))
  io.println(header(<<"NOV", 2, 9, 9>>))
  io.println(header(<<200>>))
  io.println(header(<<>>))
  io.println(nested(#(0, [])))
  io.println(nested(#(5, [#("Ada", 7), #("Ben", 1)])))
  io.println(nested(#(9, [#("Ada", 7)])))
  io.println(nested(#(3, [])))
  let assert [first, ..] = tags
  io.println(first)
  sized()
  let #(a, #(b, c)) = #(1, #("two", 3.0))
  io.println(int.to_string(a) <> b <> string.inspect(c))
}

pub fn sized() {
  let packet = <<300:16, -2:8, 513:16-little, 70000:32, -1:16>>
  io.println(string.inspect(packet))
  case packet {
    <<length:16, delta:signed, flags:16-little, big:size(32), neg:16-signed>> ->
      io.println(string.join([int.to_string(length), int.to_string(delta), int.to_string(flags), int.to_string(big), int.to_string(neg)], " "))
    _ -> io.println("no match")
  }
  case <<1, 44, 9>> {
    <<300:16, rest:bytes>> -> io.println("literal 300 then " <> string.inspect(rest))
    _ -> io.println("no literal")
  }
  case <<255, 254>> {
    <<x:16-signed>> -> io.println("signed " <> int.to_string(x))
    _ -> io.println("short")
  }
  case <<1, 2, 3>> {
    <<_:24>> -> io.println("three bytes")
    _ -> io.println("other")
  }
  io.println(string.inspect(<<65_537:24-little, 250>>))
}
