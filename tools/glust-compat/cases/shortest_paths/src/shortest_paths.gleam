import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/set.{type Set}
import gleam/string

pub type Edge {
  Edge(to: String, cost: Int)
}

pub type Graph =
  Dict(String, List(Edge))

fn graph_from(lines: List(String)) -> Result(Graph, String) {
  use graph, line <- list.try_fold(lines, dict.new())
  case string.split(line, " ") {
    [from, to, cost] -> {
      use cost <- result.try(
        int.parse(cost) |> result.replace_error("bad cost: " <> cost),
      )
      Ok(dict.upsert(graph, from, fn(edges) {
        case edges {
          Some(edges) -> [Edge(to, cost), ..edges]
          None -> [Edge(to, cost)]
        }
      }))
    }
    _ -> Error("bad line: " <> line)
  }
}

fn shortest(graph: Graph, start: String) -> Dict(String, Int) {
  loop(graph, [#(0, start)], dict.new(), set.new())
}

fn loop(
  graph: Graph,
  queue: List(#(Int, String)),
  best: Dict(String, Int),
  done: Set(String),
) -> Dict(String, Int) {
  case list.sort(queue, fn(a, b) { int.compare(a.0, b.0) }) {
    [] -> best
    [#(dist, node), ..rest] ->
      case set.contains(done, node) {
        True -> loop(graph, rest, best, done)
        False -> {
          let edges = dict.get(graph, node) |> result.unwrap([])
          let next =
            list.map(edges, fn(e) { #(dist + e.cost, e.to) })
            |> list.append(rest)
          loop(graph, next, dict.insert(best, node, dist), set.insert(done, node))
        }
      }
  }
}

fn word_counts(text: String) -> List(#(String, Int)) {
  text
  |> string.lowercase
  |> string.split(" ")
  |> list.filter(fn(w) { w != "" })
  |> list.fold(dict.new(), fn(counts, w) {
    dict.upsert(counts, w, fn(n) { option.unwrap(n, 0) + 1 })
  })
  |> dict.to_list
  |> list.sort(fn(a, b) {
    int.compare(b.1, a.1) |> order.break_tie(string.compare(a.0, b.0))
  })
}

pub fn main() -> Nil {
  let lines = ["a b 4", "a c 1", "c b 2", "b d 1", "c d 5"]
  let assert Ok(graph) = graph_from(lines)
  echo shortest(graph, "a")
  echo graph_from(["a b x"])
  echo graph_from(["oops"])
  echo shortest(graph, "d")
  echo word_counts("The cat and the hat  and THE bat")
  Nil
}
