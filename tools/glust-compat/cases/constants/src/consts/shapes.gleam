import gleam/option.{type Option, Some}

pub type Point {
  Point(x: Int, y: Int, label: String)
}

pub type Mode {
  Draft
  Final(version: Int)
}

pub const origin = Point(0, 0, "origin")

pub const modes = [Draft, Final(1), Final(2)]

pub const greeting = "hello"

pub const flag = True

pub const maybe = Some("x")

pub const nothing: Option(Int) = option.None
