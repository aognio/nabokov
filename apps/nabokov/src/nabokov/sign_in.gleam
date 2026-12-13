//// Sign-in by link for remote mode (N13.2; design/remote-access.md): the
//// app side of nabokov_core/signin. This module makes the random tokens,
//// keeps their SHA-256 in the database, hands messages to a sender and
//// keeps the short log. The core decides; this module stores and sends.
////
//// Only the `outbox` sender exists: it writes each message to a file and
//// sends nothing. A real sender waits on the owner (N13.4).

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import glust_fs
import glust_hash
import glust_sqlite.{type Connection, Int, Null, SqlError, Text}
import nabokov_core/signin.{
  type Address, type Delivery, type Link, type Session, type Sent, Address, Failed, Link, Refused,
  Sent, Session,
}

/// The ways to deliver a message. A sum type, not a record of functions:
/// Glust cannot keep a capturing closure in a record yet (devnote
/// 2026-12-10-glust-function-fields-in-records), and the list of senders
/// is short and known.
pub type Sender {
  /// Each message is appended to the file at `path` and nothing is sent.
  /// For tests and local trials only; remote mode refuses it together with
  /// a public address (N13.3).
  Outbox(path: String)
}

pub fn sender_name(sender: Sender) -> String {
  case sender {
    Outbox(_) -> "outbox"
  }
}

/// Whether the sender reaches a person. Remote mode needs one that does.
pub fn delivers(sender: Sender) -> Bool {
  case sender {
    Outbox(_) -> False
  }
}

/// The delivery port: hand a message to a sender.
pub fn deliver(sender: Sender, d: Delivery) -> Sent {
  case sender {
    Outbox(path) -> {
      let block =
        "To: "
        <> signin.channel_code(d.to.channel)
        <> ":"
        <> d.to.value
        <> "\nSubject: "
        <> d.subject
        <> "\n\n"
        <> d.body
        <> "\n----\n"
      case glust_fs.append_text(path, block) {
        Ok(_) -> Sent
        Error(_) -> Failed("could not write the outbox at " <> path)
      }
    }
  }
}

/// The outbox file for a database: next to it, so a trial keeps its
/// messages with its data.
pub fn outbox_path(db_path: String) -> String {
  db_path <> ".outbox.txt"
}

fn token() -> Result(String, String) {
  glust_hash.random_hex(signin.token_bytes)
}

pub fn hash(token: String) -> String {
  glust_hash.sha256_text(token)
}

/// The form key of a session, made from its token, so it is never stored
/// and differs for every session (design: "Each session has its own form
/// key").
pub fn form_key(session_token: String) -> String {
  glust_hash.sha256_text("nabokov form key:" <> session_token)
}

// --- storage ---------------------------------------------------------------

fn sql(r: Result(a, glust_sqlite.SqlError)) -> Result(a, String) {
  result.map_error(r, fn(e) {
    let SqlError(message) = e
    message
  })
}

fn address_of(channel: String, value: String) -> Result(Address, String) {
  signin.parse_channel(channel) |> result.map(fn(c) { Address(c, value) })
}

fn maybe(v) -> Option(Int) {
  case v {
    Int(n) -> Some(n)
    _ -> None
  }
}

fn int_or_null(o: Option(Int)) {
  case o {
    Some(n) -> Int(n)
    None -> Null
  }
}

pub fn save_link(db: Connection, link: Link) -> Result(Nil, String) {
  glust_sqlite.execute(
    db,
    "INSERT INTO signin_links (token_hash, channel, address, created_at, expires_at, used_at) VALUES (?, ?, ?, ?, ?, ?)",
    [
      Text(link.token_hash),
      Text(signin.channel_code(link.address.channel)),
      Text(link.address.value),
      Int(link.created_at),
      Int(link.expires_at),
      int_or_null(link.used_at),
    ],
  )
  |> sql
  |> result.replace(Nil)
}

fn link_rows(db: Connection, where: String, params) -> Result(List(Link), String) {
  use rows <- result.try(
    glust_sqlite.query(
      db,
      "SELECT token_hash, channel, address, created_at, expires_at, used_at FROM signin_links WHERE "
        <> where
        <> " ORDER BY created_at",
      params,
    )
    |> sql,
  )
  list.try_map(rows, fn(row) {
    case row {
      [Text(h), Text(c), Text(a), Int(created), Int(expires), used] ->
        address_of(c, a) |> result.map(fn(addr) { Link(h, addr, created, expires, maybe(used)) })
      _ -> Error("unexpected sign-in link row")
    }
  })
}

pub fn links_for(db: Connection, address: Address) -> Result(List(Link), String) {
  link_rows(db, "channel = ? AND address = ?", [
    Text(signin.channel_code(address.channel)),
    Text(address.value),
  ])
}

pub fn find_link(db: Connection, token_hash: String) -> Result(Option(Link), String) {
  link_rows(db, "token_hash = ?", [Text(token_hash)]) |> result.map(fn(l) { option.from_result(list.first(l)) })
}

/// Mark a link used, only if it still is unused: True when this call used
/// it, so two presses at once cannot both sign in.
fn mark_used(db: Connection, token_hash: String, at: Int) -> Result(Bool, String) {
  glust_sqlite.execute(db, "UPDATE signin_links SET used_at = ? WHERE token_hash = ? AND used_at IS NULL", [
    Int(at),
    Text(token_hash),
  ])
  |> sql
  |> result.map(fn(n) { n == 1 })
}

/// A stored session with its number, for listing and signing out.
pub type Stored {
  Stored(number: Int, session: Session)
}

fn session_rows(db: Connection, where: String, params) -> Result(List(Stored), String) {
  use rows <- result.try(
    glust_sqlite.query(
      db,
      "SELECT number, token_hash, channel, address, created_at, last_used_at, ended_at, device FROM signin_sessions WHERE "
        <> where
        <> " ORDER BY number",
      params,
    )
    |> sql,
  )
  list.try_map(rows, fn(row) {
    case row {
      [Int(n), Text(h), Text(c), Text(a), Int(created), Int(last), ended, Text(device)] ->
        address_of(c, a)
        |> result.map(fn(addr) { Stored(n, Session(h, addr, created, last, maybe(ended), device)) })
      _ -> Error("unexpected sign-in session row")
    }
  })
}

pub fn sessions(db: Connection) -> Result(List(Stored), String) {
  session_rows(db, "1 = 1", [])
}

fn save_session(db: Connection, s: Session) -> Result(Nil, String) {
  glust_sqlite.execute(
    db,
    "INSERT INTO signin_sessions (token_hash, channel, address, created_at, last_used_at, ended_at, device) VALUES (?, ?, ?, ?, ?, ?, ?)",
    [
      Text(s.token_hash),
      Text(signin.channel_code(s.address.channel)),
      Text(s.address.value),
      Int(s.created_at),
      Int(s.last_used_at),
      int_or_null(s.ended_at),
      Text(s.device),
    ],
  )
  |> sql
  |> result.replace(Nil)
}

/// One line of the sign-in log. It never holds a token.
pub type Entry {
  Entry(number: Int, at: Int, what: String, channel: String, address: String, outcome: String, client: String)
}

fn log(db: Connection, at: Int, what: String, address: Option(Address), outcome: String, client: String) {
  let #(c, a) = case address {
    Some(addr) -> #(signin.channel_code(addr.channel), addr.value)
    None -> #("", "")
  }
  glust_sqlite.execute(
    db,
    "INSERT INTO signin_log (at, what, channel, address, outcome, client) VALUES (?, ?, ?, ?, ?, ?)",
    [Int(at), Text(what), Text(c), Text(a), Text(outcome), Text(client)],
  )
  |> sql
  |> result.replace(Nil)
}

pub fn log_entries(db: Connection, limit: Int) -> Result(List(Entry), String) {
  use rows <- result.try(
    glust_sqlite.query(
      db,
      "SELECT number, at, what, channel, address, outcome, client FROM signin_log ORDER BY number DESC LIMIT ?",
      [Int(limit)],
    )
    |> sql,
  )
  list.try_map(rows, fn(row) {
    case row {
      [Int(n), Int(at), Text(w), Text(c), Text(a), Text(o), Text(cl)] -> Ok(Entry(n, at, w, c, a, o, cl))
      _ -> Error("unexpected sign-in log row")
    }
  })
  |> result.map(list.reverse)
}

fn asks_from(db: Connection, client: String, since: Int) -> Result(List(Int), String) {
  glust_sqlite.query(db, "SELECT at FROM signin_log WHERE what = 'asked' AND client = ? AND at > ?", [
    Text(client),
    Int(since),
  ])
  |> sql
  |> result.map(fn(rows) {
    list.filter_map(rows, fn(r) {
      case r {
        [Int(at)] -> Ok(at)
        _ -> Error(Nil)
      }
    })
  })
}

// --- the steps ---------------------------------------------------------------

/// Someone asked for a link for `typed` from `client` (the sending
/// address). The page answers `signin.asked_answer` whatever this returns;
/// the result is for the log and for tests. `Error` is a fault of the
/// server (the database), not a refusal.
pub fn ask(
  db: Connection,
  sender: Sender,
  public: signin.PublicUrl,
  allowed: List(Address),
  typed: String,
  client: String,
  now: Int,
) -> Result(String, String) {
  let address = option.from_result(signin.parse_email(typed))
  use asks <- result.try(asks_from(db, client, now - signin.window_minutes * 60_000))
  use links <- result.try(case address {
    Some(a) -> links_for(db, a)
    None -> Ok([])
  })
  let #(outcome, logged) = case signin.ask(allowed, typed, links, asks, now) {
    signin.TooOften -> #(Ok("too often"), address)
    signin.NotAllowed -> #(Ok("not allowed"), None)
    signin.TooManyWaiting -> #(Ok("enough links waiting"), address)
    signin.Send(to) -> #(send_link(db, sender, public, to, now), Some(to))
  }
  case outcome {
    Ok(text) -> {
      use _ <- result.try(log(db, now, "asked", logged, text, client))
      Ok(text)
    }
    Error(e) -> {
      let _ = log(db, now, "asked", logged, "failed: " <> e, client)
      Error(e)
    }
  }
}

fn send_link(db, sender: Sender, public, to: Address, now: Int) -> Result(String, String) {
  use t <- result.try(token())
  use _ <- result.try(save_link(db, signin.new_link(hash(t), to, now)))
  let name = sender_name(sender)
  case deliver(sender, signin.link_message(public, to, t)) {
    Sent -> Ok("sent by " <> name)
    Refused(why) -> Ok("refused by " <> name <> ": " <> why)
    Failed(why) -> Ok("failed in " <> name <> ": " <> why)
  }
}

/// A signed-in browser: the token for its cookie, and the stored session.
pub type Started {
  Started(token: String, session: Session)
}

/// The confirm button was pressed with `link_token`. A session, or
/// `signin.unusable_answer` for every kind of bad link.
pub fn confirm(
  db: Connection,
  link_token: String,
  device: String,
  client: String,
  now: Int,
) -> Result(Started, String) {
  let h = hash(link_token)
  use found <- result.try(find_link(db, h))
  use used <- result.try(signin.use_link(found, now))
  use won <- result.try(mark_used(db, h, now))
  case won {
    False -> Error(signin.unusable_answer)
    True -> {
      use t <- result.try(token())
      let s = signin.new_session(hash(t), used.address, device, now)
      use _ <- result.try(save_session(db, s))
      use _ <- result.try(log(db, now, "started", Some(used.address), "", client))
      Ok(Started(t, s))
    }
  }
}

/// Check a session cookie's token on a request: the session, with its
/// last use moved on, or why not.
pub fn check(db: Connection, session_token: String, now: Int) -> Result(Stored, String) {
  use found <- result.try(session_rows(db, "token_hash = ?", [Text(hash(session_token))]))
  case found {
    [Stored(n, s)] ->
      case signin.touch(s, now) {
        Ok(s2) -> {
          use _ <- result.try(
            glust_sqlite.execute(db, "UPDATE signin_sessions SET last_used_at = ? WHERE number = ?", [Int(now), Int(n)])
            |> sql,
          )
          Ok(Stored(n, s2))
        }
        Error(signin.Idle) -> Error("signed out after " <> int.to_string(signin.idle_days) <> " days without use")
        Error(signin.TooOld) -> Error("signed out after " <> int.to_string(signin.max_days) <> " days")
        Error(_) -> Error("signed out")
      }
    _ -> Error("not signed in")
  }
}

/// End sessions: one by number, or every open one. How many ended.
pub fn sign_out(db: Connection, which: Option(Int), why: String, now: Int) -> Result(Int, String) {
  use open <- result.try(session_rows(db, "ended_at IS NULL", []))
  let chosen = case which {
    Some(n) -> list.filter(open, fn(s) { s.number == n })
    None -> open
  }
  list.try_fold(chosen, 0, fn(count, st) {
    use _ <- result.try(
      glust_sqlite.execute(db, "UPDATE signin_sessions SET ended_at = ? WHERE number = ?", [Int(now), Int(st.number)])
      |> sql,
    )
    use _ <- result.try(log(db, now, "ended", Some(st.session.address), why, ""))
    Ok(count + 1)
  })
}

/// Links that can no longer be used, older than a day, are kept no
/// longer than that; the log keeps the asks.
pub fn forget_old_links(db: Connection, now: Int) -> Result(Int, String) {
  glust_sqlite.execute(db, "DELETE FROM signin_links WHERE (used_at IS NOT NULL OR expires_at <= ?) AND created_at < ?", [
    Int(now),
    Int(now - 86_400_000),
  ])
  |> sql
}

/// The token in the last message the outbox holds for an address, for
/// tests and trials.
pub fn last_outbox_token(path: String, address: Address) -> Option(String) {
  case glust_fs.read_text(path) {
    Error(_) -> None
    Ok(text) ->
      string.split(text, "\n----\n")
      |> list.filter(fn(block) {
        string.starts_with(block, "To: " <> signin.channel_code(address.channel) <> ":" <> address.value <> "\n")
      })
      |> list.last
      |> result.try(fn(block) { string.split_once(block, "?token=") })
      |> result.try(fn(pair) { list.first(string.split(pair.1, "\n")) })
      |> option.from_result
  }
}
