import gleam/list
import gleam/option.{None, Some}
import nabokov_core/world.{BeliefOf, Fiction, Possible, ReaderKnowledge, RealWorld}

const all = [RealWorld, Fiction, ReaderKnowledge, BeliefOf("e1"), Possible("if-marek-stays")]

pub fn canon_views_leave_out_possible_worlds_test() {
  let scope = world.scope(None, False)
  let assert [RealWorld, Fiction, ReaderKnowledge, BeliefOf("e1")] =
    list.filter(all, fn(w) { world.in_scope(w, scope) })
  let assert True = world.is_possible(Possible("draft-b"))
  let assert False = world.is_possible(BeliefOf("e1"))
}

pub fn a_possible_world_is_shown_when_asked_for_test() {
  let named = world.scope(Some(Possible("if-marek-stays")), False)
  let assert [Possible("if-marek-stays")] = list.filter(all, fn(w) { world.in_scope(w, named) })
  let assert False = world.in_scope(Possible("draft-b"), named)
  let every = world.scope(None, True)
  let assert 5 = list.length(list.filter(all, fn(w) { world.in_scope(w, every) }))
}
