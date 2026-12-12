import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

// Two types that refer to each other directly.
pub type Chapter {
  Chapter(title: String, first: Scene)
}

pub type Scene {
  Scene(text: String, next: Option(Scene), aside: Option(Chapter))
}

// Every variant shares `id` and `words` in the same place, so Gleam allows
// `fragment.id` and `fragment.words` on any Fragment.
pub type Fragment {
  Note(id: Int, words: Int, text: String)
  Dialogue(id: Int, words: Int, speaker: String)
  Break(id: Int, words: Int)
}

pub type Tree(a) {
  Leaf
  Node(left: Tree(a), value: a, right: Tree(a))
}

fn insert(tree: Tree(Int), value: Int) -> Tree(Int) {
  case tree {
    Leaf -> Node(Leaf, value, Leaf)
    Node(left, v, _) if value < v -> Node(..tree, left: insert(left, value))
    Node(left: _, value: v, right:) if value > v ->
      Node(..tree, right: insert(right, value))
    Node(..) -> tree
  }
}

fn to_list(tree: Tree(a)) -> List(a) {
  case tree {
    Leaf -> []
    Node(left, value, right) -> list.flatten([to_list(left), [value], to_list(right)])
  }
}

fn depth(tree: Tree(a)) -> Int {
  case tree {
    Leaf -> 0
    Node(left:, right:, ..) -> 1 + int.max(depth(left), depth(right))
  }
}

fn count_scenes(scene: Scene) -> Int {
  let here = 1
  let rest = case scene.next {
    Some(next) -> count_scenes(next)
    None -> 0
  }
  let aside = case scene.aside {
    Some(Chapter(first:, ..)) -> count_scenes(first)
    None -> 0
  }
  here + rest + aside
}

fn describe(fragment: Fragment) -> String {
  let kind = case fragment {
    Note(text:, ..) -> "note " <> string.inspect(text)
    Dialogue(speaker:, ..) -> "dialogue by " <> speaker
    Break(..) -> "break"
  }
  "#" <> int.to_string(fragment.id) <> " " <> kind
}

pub fn main() -> Nil {
  let inner = Chapter("Aside", Scene("a1", Some(Scene("a2", None, None)), None))
  let book =
    Chapter(
      title: "One",
      first: Scene(
        "s1",
        next: Some(Scene("s2", next: Some(Scene("s3", None, None)), aside: Some(inner))),
        aside: None,
      ),
    )
  io.println(book.title)
  echo count_scenes(book.first)
  echo book.first.next

  let fragments = [
    Note(1, 120, "rain"),
    Dialogue(2, 40, "Ada"),
    Break(3, 0),
    Note(id: 4, text: "dawn", words: 75),
  ]
  list.each(fragments, fn(f) { io.println(describe(f)) })
  echo list.fold(fragments, 0, fn(total, f) { total + f.words })
  echo list.map(fragments, fn(f) { f.id })
  let longest = list.fold(fragments, Break(0, 0), fn(best, f) {
    case f.words > best.words {
      True -> f
      False -> best
    }
  })
  echo longest
  let assert [first, second, ..rest] = fragments
  echo #(first.id, second.id, list.length(rest))
  let renumbered = case first {
    Note(..) as n -> Note(..n, id: 100)
    other -> other
  }
  echo renumbered

  let tree = list.fold([5, 3, 8, 1, 4, 7, 9, 3, 5], Leaf, insert)
  echo to_list(tree)
  echo depth(tree)
  let strings = Node(Leaf, "m", Node(Leaf, "z", Leaf))
  echo to_list(strings)
  Nil
}
