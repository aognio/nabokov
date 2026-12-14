//// The clock and the id generator (NFR-016, NFR-017). Every time and id
//// that ends up in stored data comes from here, so tests can make two runs
//// of one script write byte-identical events.
////
//// By default these read the system clock and make random version 7 UUIDs.
//// When `NABOKOV_TEST_CLOCK` holds an RFC 3339 time, they use the test
//// clock instead: it starts at that time and moves one millisecond forward
//// on every read, and each id is made from the clock's reading and a count,
//// with no randomness. It is for tests only. Two commands that start the
//// test clock at the same time would make the same ids, so a script gives
//// each command its own start (see tools/contracts/repeatable.sh).
////
//// Ports are module functions picked at run time, not a record of functions
//// passed down, while Glust question G0.80 (closures kept in records) is
//// open. Times that never reach stored data, such as how long a call took
//// or when a sign-in link expires, keep the system clock.

import glust_counter
import glust_fs/process
import glust_time
import glust_uuid

const ticks = "nabokov test clock"

/// Milliseconds since 1970: the system clock, or the next test clock tick.
pub fn now_ms() -> Int {
  case test_start() {
    Ok(start) -> start + glust_counter.next(ticks)
    Error(Nil) -> glust_time.now_ms()
  }
}

/// The current time as RFC 3339 UTC text, from `now_ms`.
pub fn now() -> String {
  glust_time.to_rfc3339(now_ms())
}

/// A new id: a random version 7 UUID, or a repeatable one on the test clock.
pub fn new_id() -> String {
  case test_start() {
    Ok(start) -> {
      let tick = glust_counter.next(ticks)
      glust_uuid.v7_from(start + tick, tick)
    }
    Error(Nil) -> glust_uuid.v7()
  }
}

/// True when the test clock is on.
pub fn test_clock() -> Bool {
  case test_start() {
    Ok(_) -> True
    Error(Nil) -> False
  }
}

fn test_start() -> Result(Int, Nil) {
  case process.get_env("NABOKOV_TEST_CLOCK") {
    Ok(text) -> glust_time.from_rfc3339(text)
    Error(Nil) -> Error(Nil)
  }
}
