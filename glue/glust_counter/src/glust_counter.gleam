//// Named counters that live as long as the process. Gleam values never
//// change, so a program that needs "the next number" (a test clock that
//// ticks, a sequence of ids) asks this package for it.

/// The next value of the counter called `name`: 1 the first time in this
/// process, then 2, 3 and so on. Counters with different names are apart.
@external(erlang, "ports_glust_counter", "next")
pub fn next(name: String) -> Int

/// The value `next(name)` gave last, or 0 if it has not been called.
@external(erlang, "ports_glust_counter", "current")
pub fn current(name: String) -> Int
