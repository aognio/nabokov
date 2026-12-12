//// Opaque types, aliases, constants matched by patterns (also one
//// imported by name), label shorthand, gleam/bool. Patches 0077, 0078.
import gleam/bool
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string
import shelf.{type Label}
import tags.{Tag, starter as first}

pub type Mood {
  Calm
  Tense(level: Int)
}

pub type Scene {
  Scene(title: Label, mood: Mood, words: Int)
}

const opening = Scene(title: "Dawn", mood: Calm, words: 120)

const scenes = [opening, Scene(title: "Storm", mood: Tense(3), words: 900)]

type Pairing =
  #(Label, Int)

fn describe(scene: Scene) -> String {
  let Scene(title:, mood:, words:) = scene
  let mood_text = case mood {
    Calm -> "calm"
    Tense(level:) if level > 2 -> "very tense"
    Tense(..) -> "tense"
  }
  title <> " (" <> mood_text <> ", " <> int.to_string(words) <> " words)"
}

fn pairing(scene: Scene) -> Pairing {
  #(scene.title, scene.words)
}

fn check(words: Int) -> String {
  use <- bool.guard(when: words == 0, return: "empty")
  use <- bool.lazy_guard(words > 500, fn() { "long" })
  "short"
}

pub fn main() -> Nil {
  let Tag(name:, ..) = first
  io.println(name <> " weighs " <> int.to_string(first.weight))
  list.each(scenes, fn(s) { io.println(describe(s)) })
  echo list.map(scenes, pairing)
  echo list.map([0, 120, 900], check)
  echo #(bool.and(True, False), bool.or(True, False), bool.exclusive_or(True, False))
  echo #(bool.nand(True, True), bool.nor(False, False), bool.exclusive_nor(True, True))
  echo bool.to_string(bool.negate(False))
  let s = shelf.new("Drafts")
  let result =
    shelf.add(s, "a")
    |> result.try(shelf.add(_, "b"))
    |> result.try(shelf.add(_, "c"))
    |> result.try(shelf.add(_, "d"))
  let _ = echo result |> result.map(shelf.items)
  let assert Ok(two) = shelf.add(s, "x") |> result.try(shelf.add(_, "y"))
  echo shelf.items(two)
  echo shelf.default_limit
  let Scene(title: t, ..) = opening
  echo string.uppercase(t)
  echo opening.mood
  echo Scene(..opening, mood: Tense(level: 1))
  Nil
}
