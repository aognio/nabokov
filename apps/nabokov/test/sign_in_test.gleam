//// Sign-in by link through the outbox (N13.2): nothing is sent anywhere.
//// Addresses are made up (example.org).

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import glust_fs
import nabokov/sign_in
import nabokov/store
import nabokov_core/signin.{Address, Email}

const minute = 60_000

fn setup() {
  let assert Ok(db) = store.open(":memory:")
  let assert Ok(dir) = glust_fs.make_temp_dir("nabokov-signin")
  let path = glust_fs.join(dir, "novel.db.outbox.txt")
  let assert Ok(public) = signin.parse_public_url("https://nabokov.example.org")
  #(db, sign_in.Outbox(path), path, public, dir)
}

pub fn a_link_signs_in_once_test() {
  let #(db, outbox, path, public, dir) = setup()
  let author = Address(Email, "author@example.org")
  let now = 1_800_000_000_000
  let assert Ok("sent by outbox") =
    sign_in.ask(db, outbox, public, [author], "Author@example.org", "127.0.0.1", now)
  let assert Some(token) = sign_in.last_outbox_token(path, author)
  let assert 64 = string.length(token)
  // Only the hash is kept.
  let assert Ok([link]) = sign_in.links_for(db, author)
  let assert True = link.token_hash == sign_in.hash(token) && link.token_hash != token
  let assert Ok(text) = glust_fs.read_text(path)
  let assert True = string.contains(text, "https://nabokov.example.org/sign-in/confirm?token=" <> token)
  let assert Ok(started) = sign_in.confirm(db, token, "Test browser", "127.0.0.1", now + minute)
  let assert Error(again) = sign_in.confirm(db, token, "Test browser", "127.0.0.1", now + minute)
  let assert True = again == signin.unusable_answer
  let assert Ok(sign_in.Stored(1, _)) = sign_in.check(db, started.token, now + 2 * minute)
  let assert Error("not signed in") = sign_in.check(db, token, now + 2 * minute)
  let assert Error(_) = sign_in.check(db, started.token, now + 8 * 86_400_000)
  let assert Ok(1) = sign_in.sign_out(db, None, "signed out from the command line", now + 3 * minute)
  let assert Error("signed out") = sign_in.check(db, started.token, now + 4 * minute)
  let assert Ok(0) = sign_in.sign_out(db, Some(1), "again", now + 5 * minute)
  // The log never holds a token.
  let assert Ok(entries) = sign_in.log_entries(db, 10)
  let assert ["asked", "started", "ended"] = list.map(entries, fn(e) { e.what })
  let assert False =
    list.any(entries, fn(e) {
      string.contains(e.outcome <> e.address <> e.client, token)
      || string.contains(e.outcome <> e.address <> e.client, started.token)
    })
  let _ = glust_fs.delete_dir_all(dir)
}

pub fn strangers_and_floods_get_nothing_test() {
  let #(db, outbox, path, public, dir) = setup()
  let author = Address(Email, "author@example.org")
  let now = 1_800_000_000_000
  let assert Ok("not allowed") = sign_in.ask(db, outbox, public, [author], "someone@example.org", "10.0.0.9", now)
  let assert Error(_) = glust_fs.read_text(path)
  let assert Ok("sent by outbox") = sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.1", now)
  let assert Ok("sent by outbox") = sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.2", now)
  let assert Ok("sent by outbox") = sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.3", now)
  let assert Ok("enough links waiting") =
    sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.4", now)
  // An expired link cannot be used, and gets the same refusal.
  let assert Some(token) = sign_in.last_outbox_token(path, author)
  let assert Error(late) = sign_in.confirm(db, token, "", "10.0.0.3", now + 15 * minute)
  let assert Error(unknown) = sign_in.confirm(db, "00", "", "10.0.0.3", now)
  let assert True = late == signin.unusable_answer && unknown == late
  // Five asks from one client in a quarter of an hour are the most.
  let later = now + 20 * minute
  let assert [_, _, _, _, _] =
    list.map([1, 2, 3, 4, 5], fn(_) {
      sign_in.ask(db, outbox, public, [author], "nobody@example.org", "10.0.0.7", later)
    })
  let assert Ok("too often") = sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.7", later)
  let assert Ok("sent by outbox") = sign_in.ask(db, outbox, public, [author], "author@example.org", "10.0.0.8", later)
  let assert Ok(n) = sign_in.forget_old_links(db, now + 2 * 86_400_000)
  let assert 4 = n
  let _ = glust_fs.delete_dir_all(dir)
}

pub fn form_keys_differ_per_session_test() {
  let a = sign_in.form_key("aa")
  let assert True = a != sign_in.form_key("ab") && a != sign_in.hash("aa") && string.length(a) == 64
}
