import gleam/option.{None, Some}
import nabokov_core/signin.{
  Active, Address, Email, Idle, NotAllowed, Send, SignedOut, TooManyWaiting, TooOften, TooOld,
}

const minute = 60_000

const day = 86_400_000

pub fn asking_gives_nothing_away_test() {
  let author = Address(Email, "author@example.org")
  let allowed = [author]
  let now = 1_000_000_000
  let assert Send(sent_to) = signin.ask(allowed, "  Author@Example.org ", [], [], now)
  let assert True = sent_to == author
  let assert NotAllowed = signin.ask(allowed, "someone@example.org", [], [], now)
  let assert NotAllowed = signin.ask(allowed, "not an address", [], [], now)
  // Three waiting links are the most; used or expired ones do not count.
  let waiting = [
    signin.new_link("a", author, now - minute),
    signin.new_link("b", author, now - minute),
    signin.new_link("c", author, now - minute),
  ]
  let assert TooManyWaiting = signin.ask(allowed, "author@example.org", waiting, [], now)
  let assert Ok(used) = signin.use_link(Some(signin.new_link("d", author, now)), now)
  let old = signin.new_link("e", author, now - 20 * minute)
  let two = [used, old, signin.new_link("f", author, now), signin.new_link("g", author, now)]
  let assert Send(_) = signin.ask(allowed, "author@example.org", two, [], now)
  // Five asks from one IP in a quarter of an hour are the most.
  let asks = [now - minute, now - 2 * minute, now - 3 * minute, now - 4 * minute, now - 5 * minute]
  let assert TooOften = signin.ask(allowed, "author@example.org", [], asks, now)
  // Eleven minutes on, the oldest of the five is outside the window.
  let assert Send(_) = signin.ask(allowed, "author@example.org", [], [now - 16 * minute, ..asks], now + 11 * minute)
}

pub fn a_link_works_once_for_fifteen_minutes_test() {
  let author = Address(Email, "author@example.org")
  let now = 5_000_000
  let link = signin.new_link("h", author, now)
  let assert Ok(used) = signin.use_link(Some(link), now + 14 * minute)
  let assert Some(_) = used.used_at
  let assert Error(again) = signin.use_link(Some(used), now + 14 * minute)
  let assert Error(late) = signin.use_link(Some(link), now + 15 * minute)
  let assert Error(unknown) = signin.use_link(None, now)
  let assert True = again == signin.unusable_answer && late == again && unknown == again
}

pub fn sessions_end_test() {
  let author = Address(Email, "author@example.org")
  let start = 9_000_000_000
  let s = signin.new_session("s", author, "Firefox", start)
  let assert Active = signin.session_state(s, start + 6 * day)
  let assert Idle = signin.session_state(s, start + 7 * day)
  // Used every few days, it still ends after 30 days.
  let assert Ok(s) = signin.touch(s, start + 6 * day)
  let assert Ok(s) = signin.touch(s, start + 12 * day)
  let assert Ok(s) = signin.touch(s, start + 18 * day)
  let assert Ok(s) = signin.touch(s, start + 24 * day)
  let assert Active = signin.session_state(s, start + 29 * day)
  let assert Error(TooOld) = signin.touch(s, start + 30 * day)
  let assert 86_400 = signin.cookie_max_age(s, start + 29 * day)
  let out = signin.sign_out(s, start + 25 * day)
  let assert SignedOut = signin.session_state(out, start + 25 * day)
  let assert True = signin.sign_out(out, start + 26 * day) == out
}

pub fn addresses_urls_and_cookies_test() {
  let assert Error(_) = signin.parse_email("a@b")
  let assert Error(_) = signin.parse_email("@example.org")
  let assert Error(_) = signin.parse_email("a b@example.org")
  let assert Error(_) = signin.parse_email("a@b@example.org")
  let assert Ok(public) = signin.parse_public_url("https://Nabokov.Example.org/")
  let assert "https://nabokov.example.org" = public.origin
  let assert "nabokov.example.org" = public.host
  let assert Error(_) = signin.parse_public_url("http://nabokov.example.org")
  let assert Error(_) = signin.parse_public_url("https://nabokov.example.org/app")
  let assert Error(_) = signin.parse_public_url("https://user@nabokov.example.org")
  let assert Ok(_) = signin.parse_public_url("https://nabokov.example.org:8443")
  let to = Address(Email, "author@example.org")
  let message = signin.link_message(public, to, "abc123")
  let assert True = message.to == to
  let assert "https://nabokov.example.org/sign-in/confirm?token=abc123" = signin.link_url(public, "abc123")
  let assert "__Host-nabokov_session=tok; Max-Age=60; Path=/; Secure; HttpOnly; SameSite=Lax" =
    signin.session_cookie("tok", 60)
  let assert Some("tok") = signin.token_in_cookies("theme=dark; __Host-nabokov_session=tok; other=1")
  let assert None = signin.token_in_cookies("theme=dark; nabokov_session=tok")
  let assert None = signin.token_in_cookies("__Host-nabokov_session=")
  let assert Ok(Email) = signin.parse_channel("Email")
  let assert Error(_) = signin.parse_channel("pigeon")
}
