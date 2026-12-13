//// Sign-in by magic link (N13.2; FR-WEB-005..008; design page
//// docs/src/design/remote-access.md): the rules, as plain data.
////
//// The app makes the random tokens and their SHA-256 hashes, keeps the
//// rows and sends the messages; this module decides. Nothing here does
//// I/O, reads a clock or knows a token: links and sessions are held by
//// their hash, and times are milliseconds since 1970 passed in.
////
//// - Asking for a link always gets the same answer, so the page never says
////   which addresses may sign in. Only an allowed address with fewer than
////   `max_waiting` unused, unexpired links gets a new one.
//// - A link works once, for `link_minutes`, and only through the confirm
////   button. Unknown, used and expired links get the same refusal.
//// - A session ends after `idle_days` without use or `max_days` in all,
////   or when the author signs it out.
//// - One sending address (an IP) may ask `asks_per_window` times in
////   `window_minutes`.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub const link_minutes = 15

pub const max_waiting = 3

pub const idle_days = 7

pub const max_days = 30

pub const asks_per_window = 5

pub const window_minutes = 15

/// Bytes of randomness in a link token or a session token (256 bits).
pub const token_bytes = 32

const minute_ms = 60_000

const day_ms = 86_400_000

/// How a link reaches the author. Only email is planned for the first
/// version; the others wait on the owner's choice of provider.
pub type Channel {
  Email
  Sms
  WhatsApp
}

pub fn channel_code(c: Channel) -> String {
  case c {
    Email -> "email"
    Sms -> "sms"
    WhatsApp -> "whatsapp"
  }
}

pub fn parse_channel(code: String) -> Result(Channel, String) {
  case string.lowercase(string.trim(code)) {
    "email" -> Ok(Email)
    "sms" -> Ok(Sms)
    "whatsapp" -> Ok(WhatsApp)
    other -> Error("no sign-in channel " <> other <> "; there are email, sms and whatsapp")
  }
}

/// An address the author signs in with.
pub type Address {
  Address(channel: Channel, value: String)
}

/// An email address folded to lower case, with a check that it looks like
/// one: one `@`, something on each side, a dot in the domain, no spaces.
/// It is not proof that mail arrives; the link is.
pub fn parse_email(text: String) -> Result(Address, String) {
  let t = string.lowercase(string.trim(text))
  case string.split(t, "@") {
    [local, domain] ->
      case
        local != ""
        && string.contains(domain, ".")
        && !string.starts_with(domain, ".")
        && !string.ends_with(domain, ".")
        && !string.contains(t, " ")
        && string.length(t) <= 254
      {
        True -> Ok(Address(Email, t))
        False -> Error("not an email address: " <> text)
      }
    _ -> Error("not an email address: " <> text)
  }
}

/// A waiting or used sign-in link, held by its token's hash.
pub type Link {
  Link(
    token_hash: String,
    address: Address,
    created_at: Int,
    expires_at: Int,
    used_at: Option(Int),
  )
}

pub fn new_link(token_hash: String, address: Address, now: Int) -> Link {
  Link(token_hash, address, now, now + link_minutes * minute_ms, None)
}

pub fn is_waiting(link: Link, now: Int) -> Bool {
  link.used_at == None && now < link.expires_at
}

/// What to do with a request for a link. The page answers the same way in
/// every case (`asked_answer`); only `Send` sends anything.
pub type Ask {
  Send(Address)
  /// Not an allowed address, or not an address at all.
  NotAllowed
  /// The address already has `max_waiting` links waiting.
  TooManyWaiting
  /// The sending IP asked too often lately.
  TooOften
}

/// Decide a request for a link. `allowed` are the author's addresses;
/// `links` are the links already made for the typed address; `asks` are
/// the times this IP asked, any address.
pub fn ask(allowed: List(Address), typed: String, links: List(Link), asks: List(Int), now: Int) -> Ask {
  let recent = list.count(asks, fn(t) { now - t < window_minutes * minute_ms })
  case recent >= asks_per_window, parse_email(typed) {
    True, _ -> TooOften
    False, Error(_) -> NotAllowed
    False, Ok(address) ->
      case list.contains(allowed, address) {
        False -> NotAllowed
        True ->
          case list.count(links, fn(l) { l.address == address && is_waiting(l, now) }) >= max_waiting {
            True -> TooManyWaiting
            False -> Send(address)
          }
      }
  }
}

/// What the sign-in page says after any request for a link.
pub const asked_answer = "If that address can sign in, a link is on its way. It works once, for 15 minutes."

/// What the confirm page says for a link that cannot be used, whatever the
/// reason.
pub const unusable_answer = "This link no longer works. Ask for a new one."

/// Use a link: it must exist, be unused and not expired. The link as used,
/// to store, or the one refusal for every case.
pub fn use_link(found: Option(Link), now: Int) -> Result(Link, String) {
  case found {
    Some(link) ->
      case is_waiting(link, now) {
        True -> Ok(Link(..link, used_at: Some(now)))
        False -> Error(unusable_answer)
      }
    None -> Error(unusable_answer)
  }
}

/// A signed-in browser, held by its token's hash.
pub type Session {
  Session(
    token_hash: String,
    address: Address,
    created_at: Int,
    last_used_at: Int,
    ended_at: Option(Int),
    /// How the browser names itself (its User-Agent), cut short; for the
    /// author's list of sessions only.
    device: String,
  )
}

pub fn new_session(token_hash: String, address: Address, device: String, now: Int) -> Session {
  Session(token_hash, address, now, now, None, string.slice(device, 0, 200))
}

pub type SessionState {
  Active
  SignedOut
  Idle
  TooOld
}

pub fn session_state(s: Session, now: Int) -> SessionState {
  case s.ended_at {
    Some(_) -> SignedOut
    None ->
      case now - s.created_at >= max_days * day_ms, now - s.last_used_at >= idle_days * day_ms {
        True, _ -> TooOld
        _, True -> Idle
        False, False -> Active
      }
  }
}

/// The session after a request: still active, with its last use moved on.
pub fn touch(s: Session, now: Int) -> Result(Session, SessionState) {
  case session_state(s, now) {
    Active -> Ok(Session(..s, last_used_at: now))
    other -> Error(other)
  }
}

pub fn sign_out(s: Session, now: Int) -> Session {
  case s.ended_at {
    Some(_) -> s
    None -> Session(..s, ended_at: Some(now))
  }
}

/// Seconds the cookie may live: until the session is too old, at most.
pub fn cookie_max_age(s: Session, now: Int) -> Int {
  int.max(0, { s.created_at + max_days * day_ms - now } / 1000)
}

/// The public address the pages are reached at, such as
/// https://nabokov.example.org, without a path.
pub type PublicUrl {
  PublicUrl(origin: String, host: String)
}

/// Parse `--public-url`: https only, a host, an optional port, and no path
/// beyond "/", query or fragment.
pub fn parse_public_url(text: String) -> Result(PublicUrl, String) {
  let t = string.trim(text)
  case string.starts_with(t, "https://") {
    False -> Error("--public-url must start with https://, not " <> text)
    True -> {
      let rest = string.drop_start(t, 8)
      let rest = case string.ends_with(rest, "/") {
        True -> string.drop_end(rest, 1)
        False -> rest
      }
      let host = string.lowercase(rest)
      case
        host != ""
        && !string.contains(host, "/")
        && !string.contains(host, "?")
        && !string.contains(host, "#")
        && !string.contains(host, "@")
        && !string.contains(host, " ")
      {
        True -> Ok(PublicUrl("https://" <> host, host))
        False -> Error("--public-url is a scheme and a host, such as https://nabokov.example.org, not " <> text)
      }
    }
  }
}

/// The link in the message.
pub fn link_url(public: PublicUrl, token: String) -> String {
  public.origin <> "/sign-in/confirm?token=" <> token
}

/// A message to send: what goes to the delivery port. It holds the link
/// and nothing from the author's work.
pub type Delivery {
  Delivery(to: Address, subject: String, body: String)
}

pub fn link_message(public: PublicUrl, to: Address, token: String) -> Delivery {
  Delivery(
    to,
    "Sign in to Nabokov",
    "Open this link to sign in to Nabokov at "
      <> public.host
      <> ". It works once, for "
      <> int.to_string(link_minutes)
      <> " minutes:\n\n"
      <> link_url(public, token)
      <> "\n\nIf you did not ask for it, do nothing: no one can use it without this message.\n",
  )
}

/// What a sender reports, as plain data.
pub type Sent {
  Sent
  /// The sender will not send this (a channel it does not handle, an
  /// address it refuses). Nothing was sent.
  Refused(String)
  /// The sender tried and failed (the mail program failed, a network
  /// error). It may be tried again.
  Failed(String)
}

/// The cookie that holds a session token. `__Host-` makes browsers insist
/// on Secure, Path=/ and no Domain.
pub const cookie_name = "__Host-nabokov_session"

pub fn session_cookie(token: String, max_age: Int) -> String {
  cookie_name
  <> "="
  <> token
  <> "; Max-Age="
  <> int.to_string(max_age)
  <> "; Path=/; Secure; HttpOnly; SameSite=Lax"
}

pub fn clear_cookie() -> String {
  cookie_name <> "=; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax"
}

/// The session token in a `Cookie` header, if any.
pub fn token_in_cookies(header: String) -> Option(String) {
  string.split(header, ";")
  |> list.map(string.trim)
  |> list.find_map(fn(part) {
    case string.split_once(part, "=") {
      Ok(#(name, value)) if name == cookie_name && value != "" -> Ok(value)
      _ -> Error(Nil)
    }
  })
  |> option.from_result
}
