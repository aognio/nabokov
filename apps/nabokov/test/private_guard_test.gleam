import glust_json.{Array, Int, Object, String}
import nabokov/private_guard.{Kept, Private}

pub fn nothing_private_keeps_everything_test() {
  let value = Object([#("id", String("a1"))])
  let assert Kept(same, 0) = private_guard.scrub(value, [])
  let assert True = same == value
}

pub fn a_private_answer_is_withheld_test() {
  let assert Private = private_guard.scrub(Object([#("id", String("m1")), #("title", String("Kitchen"))]), ["m1"])
}

pub fn private_elements_are_dropped_and_counted_test() {
  let value =
    Object([
      #("id", String("e1")),
      #(
        "mentions",
        Array([
          Object([#("artifact_id", String("a1"))]),
          Object([#("artifact_id", String("m1"))]),
          Object([#("link", Object([#("to_id", String("m1"))]))]),
        ]),
      ),
      #("count", Int(3)),
    ])
  let assert Kept(Object([#("id", _), #("mentions", Array([kept])), #("count", Int(3))]), 2) =
    private_guard.scrub(value, ["m1"])
  let assert True = kept == Object([#("artifact_id", String("a1"))])
}

pub fn other_fields_with_the_same_text_are_not_ids_test() {
  let assert Kept(_, 0) = private_guard.scrub(Object([#("title", String("m1"))]), ["m1"])
}
