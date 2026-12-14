import glust_counter

pub fn counts_from_one_test() {
  let assert 0 = glust_counter.current("a")
  let assert 1 = glust_counter.next("a")
  let assert 2 = glust_counter.next("a")
  let assert 2 = glust_counter.current("a")
}

pub fn names_are_apart_test() {
  let assert 1 = glust_counter.next("b")
  let assert 1 = glust_counter.next("c")
  let assert 2 = glust_counter.next("b")
  let assert 1 = glust_counter.current("c")
}
