import gleam/option.{None}
import gleam/string
import glust_sqlite
import nabokov/service
import nabokov/store
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/composition
import nabokov_core/details
import nabokov_core/kinds

/// Two writers read the same composition at version 1. The first change is
/// saved; the second, made from the same old version, is refused rather
/// than written over the first (the version check in save_composition).
pub fn a_stale_change_is_refused_test() {
  let assert Ok(db) = store.open(":memory:")
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.create_project(db, "Book", service.context(kinds.Author))
  let assert Ok(c) = service.create_composition(db, project, "Chapter one", "chapter", "", ctx)
  let assert Ok(#(a, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kinds.SceneDraft, "Dusk", "The lamp fails.", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      ctx,
    )
  let target = composition.Target(a.id, "SCN-000001", 1)
  let assert Ok(#(first, e1)) =
    composition.add_item(ctx, c, "i1", target, composition.FollowLatest, "", None, "e1")
  let assert Ok(#(second, e2)) =
    composition.add_item(ctx, c, "i2", target, composition.PinCurrent, "", None, "e2")
  let assert Ok(Nil) = store.save_composition(db, c.version, first, e1)
  let assert Error(message) = store.save_composition(db, c.version, second, e2)
  let assert True = string.contains(message, "was changed by someone else")
  let assert Ok(stored) = service.find_composition(db, project, "CMP-000001")
  let assert 2 = stored.version
  let assert [_] = stored.items
  let _ = glust_sqlite.close(db)
  Nil
}
