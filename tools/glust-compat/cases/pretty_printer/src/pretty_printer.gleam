import gleam/int
import gleam/list
import gleam/string
import gleam/string_tree.{type StringTree}

pub type Doc {
  Text(String)
  Line
  Nest(Int, Doc)
  Concat(List(Doc))
  Group(Doc)
}

pub type Mode {
  Flat
  Break
}

pub type Json {
  JNull
  JBool(Bool)
  JNum(Int)
  JStr(String)
  JList(List(Json))
  JObj(List(#(String, Json)))
}

fn fits(items: List(#(Int, Mode, Doc)), width: Int) -> Bool {
  case width < 0, items {
    True, _ -> False
    False, [] -> True
    False, [#(i, m, doc), ..rest] ->
      case doc {
        Text(s) -> fits(rest, width - string.length(s))
        Line ->
          case m {
            Flat -> fits(rest, width - 1)
            Break -> True
          }
        Nest(j, d) -> fits([#(i + j, m, d), ..rest], width)
        Concat(ds) -> fits(list.append(list.map(ds, fn(d) { #(i, m, d) }), rest), width)
        Group(d) -> fits([#(i, Flat, d), ..rest], width)
      }
  }
}

fn layout(items: List(#(Int, Mode, Doc)), width: Int, used: Int, acc: StringTree) -> StringTree {
  case items {
    [] -> acc
    [#(i, m, doc), ..rest] ->
      case doc {
        Text(s) -> layout(rest, width, used + string.length(s), string_tree.append(acc, s))
        Line ->
          case m {
            Flat -> layout(rest, width, used + 1, string_tree.append(acc, " "))
            Break ->
              layout(rest, width, i, string_tree.append(acc, "\n" <> string.repeat(" ", i)))
          }
        Nest(j, d) -> layout([#(i + j, m, d), ..rest], width, used, acc)
        Concat(ds) -> layout(list.append(list.map(ds, fn(d) { #(i, m, d) }), rest), width, used, acc)
        Group(d) ->
          case fits([#(i, Flat, d)], width - used) {
            True -> layout([#(i, Flat, d), ..rest], width, used, acc)
            False -> layout([#(i, Break, d), ..rest], width, used, acc)
          }
      }
  }
}

fn pretty(doc: Doc, width: Int) -> String {
  layout([#(0, Break, doc)], width, 0, string_tree.new()) |> string_tree.to_string
}

fn bracket(open: String, items: List(Doc), close: String) -> Doc {
  let inner = list.intersperse(items, Concat([Text(","), Line]))
  Group(Concat([Text(open), Nest(2, Concat([Line, ..inner])), Line, Text(close)]))
}

fn to_doc(json: Json) -> Doc {
  case json {
    JNull -> Text("null")
    JBool(b) -> Text(case b { True -> "true" False -> "false" })
    JNum(n) -> Text(int.to_string(n))
    JStr(s) -> Text(string.inspect(s))
    JList([]) -> Text("[]")
    JList(items) -> bracket("[", list.map(items, to_doc), "]")
    JObj([]) -> Text("{}")
    JObj(fields) ->
      bracket("{", list.map(fields, fn(f) { Concat([Text(string.inspect(f.0) <> ": "), to_doc(f.1)]) }), "}")
  }
}

pub fn main() -> Nil {
  let value =
    JObj([
      #("title", JStr("The \"Gift\"")),
      #("chapters", JList([JNum(1), JNum(2), JNum(3)])),
      #("draft", JBool(True)),
      #("notes", JList([])),
      #("meta", JObj([#("author", JNull), #("tags", JList([JStr("a"), JStr("b")]))])),
    ])
  io_lines(pretty(to_doc(value), 80))
  io_lines(pretty(to_doc(value), 30))
  echo pretty(to_doc(JList([JNum(1), JNum(22)])), 4)
  Nil
}

fn io_lines(text: String) -> Nil {
  echo string.split(text, "\n")
  Nil
}
