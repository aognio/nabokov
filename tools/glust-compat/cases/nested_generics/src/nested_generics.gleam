import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

pub type Tree(k, v) {
  Empty
  Branch(key: k, value: v, children: List(Tree(k, v)))
}

pub type Event(a) {
  Added(item: a)
  Removed(item: a)
  Batch(events: List(Event(a)))
}

fn apply(state: List(a), e: Event(a)) -> List(a) {
  case e {
    Added(x) -> [x, ..state]
    Removed(x) -> list.filter(state, fn(y) { y != x })
    Batch(es) -> list.fold(es, state, apply)
  }
}

fn find(t: Tree(k, v), key: k) -> Option(v) {
  case t {
    Empty -> None
    Branch(k, v, _) if k == key -> Some(v)
    Branch(_, _, kids) -> list.find_map(kids, fn(c) { find(c, key) |> option.to_result(Nil) }) |> option.from_result
  }
}

fn nested() -> Result(Option(List(#(String, Int))), String) {
  Ok(Some([#("a", 1), #("b", 2)]))
}

fn lookup(d: Dict(String, Result(List(Int), String)), k: String) -> Result(Int, String) {
  use r <- result.try(dict.get(d, k) |> result.replace_error("missing " <> k))
  use xs <- result.try(r)
  list.first(xs) |> result.replace_error("empty " <> k)
}

fn pairs(xs: List(a), ys: List(b)) -> List(#(a, Option(b))) {
  case xs, ys {
    [], _ -> []
    [x, ..xr], [] -> [#(x, None), ..pairs(xr, [])]
    [x, ..xr], [y, ..yr] -> [#(x, Some(y)), ..pairs(xr, yr)]
  }
}

pub fn main() {
  let t = Branch("root", 0, [Branch("a", 1, [Branch("a1", 11, [])]), Branch("b", 2, []), Empty])
  echo find(t, "a1")
  echo find(t, "zz")
  echo apply([], Batch([Added(1), Added(2), Batch([Added(3), Removed(1)])]))
  echo nested()
  case nested() {
    Ok(Some([#(name, n), ..])) -> echo #(name, n)
    _ -> echo #("none", 0)
  }
  let d = dict.from_list([#("x", Ok([7, 8])), #("y", Ok([])), #("z", Error("bad z"))])
  echo lookup(d, "x")
  echo lookup(d, "y")
  echo lookup(d, "z")
  echo lookup(d, "w")
  echo pairs([1, 2, 3], ["a"])
  let deep: List(Option(Result(#(Int, List(String)), Nil))) = [Some(Ok(#(1, ["q"]))), None, Some(Error(Nil))]
  echo deep
  echo list.filter_map(deep, fn(o) { option.to_result(o, Nil) |> result.flatten })
  echo Batch([Added("x"), Removed("y")])
}
