import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type CsvError {
  UnclosedQuote(line: Int)
  WrongFieldCount(line: Int, expected: Int, got: Int)
}

type State {
  Plain
  Quoted
  QuoteInQuoted
}

fn parse_line(line: String, n: Int) -> Result(List(String), CsvError) {
  do_parse(line, Plain, "", [], n)
}

fn do_parse(
  rest: String,
  state: State,
  field: String,
  fields: List(String),
  n: Int,
) -> Result(List(String), CsvError) {
  case string.pop_grapheme(rest), state {
    Error(Nil), Quoted -> Error(UnclosedQuote(n))
    Error(Nil), _ -> Ok(list.reverse([field, ..fields]))
    Ok(#("\"", rest)), Plain if field == "" -> do_parse(rest, Quoted, field, fields, n)
    Ok(#(",", rest)), Plain | Ok(#(",", rest)), QuoteInQuoted ->
      do_parse(rest, Plain, "", [field, ..fields], n)
    Ok(#("\"", rest)), Quoted -> do_parse(rest, QuoteInQuoted, field, fields, n)
    Ok(#("\"", rest)), QuoteInQuoted -> do_parse(rest, Quoted, field <> "\"", fields, n)
    Ok(#(g, rest)), _ -> do_parse(rest, Quoted |> keep(state), field <> g, fields, n)
  }
}

fn keep(_quoted: State, state: State) -> State {
  case state {
    QuoteInQuoted -> Plain
    other -> other
  }
}

pub type Row {
  Row(title: String, chapter: Int, words: Option(Int), note: String)
}

fn to_row(fields: List(String), n: Int) -> Result(Row, CsvError) {
  case fields {
    [title, chapter, words, note] ->
      Ok(Row(
        title: string.trim(title),
        chapter: int.parse(chapter) |> result.unwrap(0),
        words: int.parse(words) |> option.from_result,
        note: note,
      ))
    _ -> Error(WrongFieldCount(n, 4, list.length(fields)))
  }
}

pub fn main() {
  let text =
    "title,chapter,words,note\n"
    <> "The harbour,1,812,\"rain, then wind\"\n"
    <> "Letters,2,,\"he said \"\"no\"\"\"\n"
    <> "\"Market, day\",4,640,\n"
    <> "Broken,5\n"
    <> "\"Open quote,6,1,x\n"
    <> "Ñandú,7,99,señal \u{1F4D6}"
  let assert Ok(#(header, body)) = string.split_once(text, "\n")
  echo parse_line(header, 1)
  let results =
    body
    |> string.split("\n")
    |> list.index_map(fn(line, i) {
      let n = i + 2
      use fields <- result.try(parse_line(line, n))
      to_row(fields, n)
    })
  list.each(results, fn(r) {
    case r {
      Ok(Row(title:, chapter:, words: Some(w), note:)) ->
        io.println(int.to_string(chapter) <> " " <> title <> " (" <> int.to_string(w) <> " words) [" <> note <> "]")
      Ok(Row(title:, chapter:, words: None, note:)) ->
        io.println(int.to_string(chapter) <> " " <> title <> " (no count) [" <> note <> "]")
      Error(e) -> io.println("error: " <> string.inspect(e))
    }
  })
  let #(ok, bad) = result.partition(results)
  echo #(list.length(ok), list.length(bad))
  let total =
    ok
    |> list.filter_map(fn(r) { option.to_result(r.words, Nil) })
    |> int.sum
  echo total
  let by_first =
    ok
    |> list.group(fn(r) { string.first(r.title) |> result.unwrap("") })
    |> dict.map_values(fn(_, rows) { list.length(rows) })
    |> dict.to_list
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  echo by_first
  echo string.to_utf_codepoints("Ñ") |> list.map(string.utf_codepoint_to_int)
}
