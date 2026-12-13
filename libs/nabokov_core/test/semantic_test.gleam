import gleam/list
import gleam/string
import nabokov_core/semantic.{Entry, Hit}

pub fn cosine_and_rank_test() {
  let assert Ok(same) = semantic.cosine([1.0, 2.0, 3.0], [2.0, 4.0, 6.0])
  let assert "1.000" = semantic.score_text(same)
  let assert Ok(0.0) = semantic.cosine([1.0, 0.0], [0.0, 5.0])
  let assert Ok(opposite) = semantic.cosine([1.0, 1.0], [-1.0, -1.0])
  let assert "-1.000" = semantic.score_text(opposite)
  let assert Error(Nil) = semantic.cosine([1.0, 2.0], [1.0, 2.0, 3.0])
  let assert Error(Nil) = semantic.cosine([0.0, 0.0], [1.0, 2.0])
  let entries = [
    Entry("far", 1, [0.0, 1.0]),
    Entry("near", 2, [1.0, 0.1]),
    Entry("broken", 1, [1.0]),
    Entry("same", 1, [2.0, 0.0]),
    Entry("near-twin", 1, [1.0, 0.1]),
  ]
  let hits = semantic.rank([1.0, 0.0], entries, 10)
  let assert ["same", "near", "near-twin", "far"] = list.map(hits, fn(h) { h.artifact_id })
  let assert [Hit("same", 1.0)] = semantic.rank([1.0, 0.0], entries, 1)
  let assert [] = semantic.rank([1.0, 0.0], [], 5)
  let assert "0.995" = semantic.score_text(0.99504)
  let assert "-0.250" = semantic.score_text(-0.25)
  let assert "1.000" = semantic.score_text(1.0)
  let assert "0.007" = semantic.score_text(0.0071)
}

pub fn vectors_round_trip_test() {
  let v = [0.5, -0.125, 1.0, 0.0, 0.3333]
  let assert Ok(back) = semantic.decode(semantic.encode(v))
  let assert True = back == v
  let assert Ok([1.0, 2.0]) = semantic.decode("1 2.0")
  let assert Error(Nil) = semantic.decode("")
  let assert Error(Nil) = semantic.decode("0.5 x")
  let long = string.repeat("a", 9000)
  let assert True = string.length(semantic.text_of("Title", long)) == semantic.max_text
  let assert "Title\n\nbody" = semantic.text_of("Title", "body")
}
