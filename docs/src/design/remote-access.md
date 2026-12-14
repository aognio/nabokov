# Remote access and sign-in by magic link

Status: **partly built** (2026-12-14). Remote mode, the sign-in by link,
sessions and the proxy guide are built and tested with a test sender, the
`outbox`, which writes each message to a file and sends nothing (see
[Built so far](#built-so-far)). No real sender is built: email (N13.4) and
SMS or WhatsApp (N13.5) wait for the owner's choice (see
[Open questions](#open-questions)), so the pages cannot yet go on the
internet for real use. The owner chose this plan on 2026-12-13 ("a magic
link ... sent to your email, or if WhatsApp or SMS are available, any of
the other channels"). Without `--public-url`, `nabokov serve` stays on
127.0.0.1 as described in the [security model](security.md).

## Why

Today the web pages trust the computer they run on. Reading needs nothing;
a change needs a key that is printed in the terminal when the server
starts. That is safe only while nobody else can reach the port. The owner
wants to open Nabokov from other devices, at an address such as
`https://nabokov.webdemos.online`, on a server where a reverse proxy
(Caddy) ends TLS and passes requests on. On a public address anyone can
reach the pages, so every page, reading included, needs a sign-in, and
the printed key does not work for a phone that never saw the terminal.

A magic link fits a one-author tool: there is no password to choose, keep
or leak, and the author proves who they are by reading a message sent to
an address they already control.

## What stays the same

- `nabokov serve` with no new option behaves as today: 127.0.0.1, no
  sign-in for reading, the printed key for changes, `--read-only`.
- The command line and the MCP server are not affected. The person at the
  command line is still the author.
- Changes made from the web are still recorded as the author's, go
  through the same core rules, and are events like any other.

## The shape

Remote mode is switched on only by explicit configuration (FR-WEB-001:
"other addresses need a flag and authentication"):

```text
nabokov serve --db novel.db --port 8080 \
  --public-url https://nabokov.webdemos.online \
  --sign-in-to author@example.org --sender sendmail
```

- Nabokov still listens on 127.0.0.1. The reverse proxy is the only thing
  that talks to it; it never listens on a public address itself.
- `--public-url` is the address people use. Requests must name its host
  (against DNS rebinding), a browser `POST` must come from its origin, and
  links in messages point to it. It must start with `https://`.
- `--sign-in-to` gives the author's addresses (an email address; later a
  phone number for SMS or WhatsApp). Only these get a link. They are
  stored in the database with the server's settings, never in an export.
- `--sender` names how links are delivered. Remote mode refuses to start
  without a sender that can actually deliver, and without at least one
  address.
- In remote mode every page needs a signed-in session. The printed key is
  not used; `--read-only` still works and still refuses every change.

## Signing in

1. **Asking.** `/sign-in` has one field: the address. Whatever is typed,
   the answer is the same: "If that address can sign in, a link is on its
   way. It works once, for 15 minutes." So the page does not tell a
   stranger which addresses are the author's.
2. **The link.** For an allowed address the server makes 32 random bytes
   from the operating system (as for today's key), keeps only their
   SHA-256 with the address, the channel, the time and an expiry of 15
   minutes, and sends `PUBLIC_URL/sign-in/confirm?token=...`. At most
   three links per address are waiting at a time; asking again after that
   is answered the same way and sends nothing.
3. **Confirming.** Opening the link does not sign in. It shows a page with
   one button, "Sign in on this device", which posts the token. This keeps
   mail scanners and link previews, which open links, from using it up.
   The token works once: a second use, an expired one or an unknown one
   gets the same "this link no longer works; ask for a new one" page.
4. **The session.** A good token makes a session: another 32 random bytes,
   kept only as a SHA-256 in the database, sent to the browser in a cookie
   named `__Host-nabokov_session` with `Secure`, `HttpOnly`, `Path=/` and
   `SameSite=Lax` (Lax so that opening a bookmarked page from another app
   keeps the session; changes are guarded separately, below). A session
   ends after 7 days without use or 30 days in all, whichever comes first.
5. **Changes.** Each session has its own form key, made from the
   session's token (a SHA-256 of a fixed prefix and the token), so it is
   never stored and a copy of the database does not give it. Every form
   carries it and every `POST` must match it and come from the
   public origin, as today's key does on the local server.
6. **Signing out.** `/sign-out` ends this session. From the command line,
   `nabokov web sessions` lists sessions (when made, last used, the device
   as the browser names it) and `nabokov web sign-out --all` or
   `--session N` ends them, for a lost phone.

Codes instead of links (a 6-digit code typed into the page) are a possible
later addition for channels where links are awkward, such as SMS. A code
is shorter, so it needs a tighter limit on tries; it is left out of the
first version.

## Delivery channels

Delivery sits behind one port in the core library: "deliver this text to
this address on this channel", with plain-data results (sent, refused,
failed and why). Adapters do the work, as for AI providers:

| Sender | What it needs | Cost and setup | New code |
|--------|---------------|----------------|----------|
| `outbox` | Nothing: writes each message to a file next to the database. | None. For tests and trials: the server says so when it starts, and only someone who can read the file can sign in. | Glue already exists (`glust_fs`). |
| `sendmail` | A mail program on the server (`sendmail`, `msmtp` or Postfix) that the owner sets up to relay mail. | The owner's mail account or relay. | Running a program with text on its input; no new crate. |
| Mail service API | An account with a mail service and its API key. | Usually a free tier, then paid. | An HTTP client (task G1.3, crate named by the owner). |
| SMS or WhatsApp | An account with a messaging provider, a sending number and its API key. | Paid per message. | The same HTTP client. |

Keys for a sender are read from the environment or a file outside the
database, never stored in it, never logged and never exported (as
FR-AI-004 for AI keys). The message holds the link and nothing from the
author's work.

## Behind the reverse proxy

The deployment the owner described: Caddy on the server ends TLS (with
certificates from Certbot) and proxies `nabokov.webdemos.online` to
`127.0.0.1:8080`. An example site block:

```text
nabokov.webdemos.online {
  tls /etc/letsencrypt/live/nabokov.webdemos.online/fullchain.pem /etc/letsencrypt/live/nabokov.webdemos.online/privkey.pem
  header Strict-Transport-Security "max-age=31536000"
  reverse_proxy 127.0.0.1:8080
}
```

Nabokov reads `X-Forwarded-For` only when the request comes from
127.0.0.1, and uses it only to limit how often one address may ask for
links (five a quarter of an hour). Setting up the server itself is a
separate task, not part of Nabokov.

## Threats and answers

| Threat | Answer |
|--------|--------|
| Someone guesses a link or a session | 256 random bits each; only hashes are stored, so a copy of the database does not give a working link or session. |
| A link is forwarded or seen later | Works once, for 15 minutes, and only after pressing the button. |
| Mail scanners open the link | Opening it changes nothing; only the button's `POST` signs in. |
| Someone learns which addresses can sign in | Every request gets the same answer and takes about the same time. |
| Flooding the author with links | At most three waiting links per address, and a limit per sending address. |
| Another site makes a change in the author's name | The form key of the session, plus the same-origin check. |
| A stolen phone or browser | Sessions expire, and `nabokov web sign-out` ends them from the command line. |
| The author's mailbox is taken over | Then Nabokov is too, as with any magic-link sign-in. Using a phone channel as well does not change that for the first version. |
| DNS rebinding or a wrong host | Requests must name the public host. |

## What is recorded

Sign-ins are not part of the novel, so they are not domain events and do
not appear in exports or in `doctor --replay`. A separate table keeps the
waiting links (hashes), the sessions (hashes) and a short log: link asked
for (address, channel, sent or not), session started, session ended. The
log never holds a token. `nabokov web sessions --log` shows it.

## Built so far

- **N13.2** (done): the rules are plain data in the core
  (`nabokov_core/signin`): links, sessions, the limits, the same answers,
  the public address, the cookie, and the delivery port (a message in,
  sent, refused or failed out). The app (`nabokov/sign_in`) makes the
  tokens, keeps their hashes in schema 29 (`signin_links`,
  `signin_sessions`, `signin_log`) and hands messages to a sender. The
  only sender is the `outbox`, which appends each message to
  `DATABASE.outbox.txt` and sends nothing. Senders are a short list of
  kinds, not records of functions, because Glust cannot yet keep a
  closure in a record.
- **N13.3** (done): `serve --public-url URL --sign-in-to ADDRESS --sender
  outbox` is remote mode: the sign-in, confirm and sign-out pages, the
  session cookie and form key, the public host and origin checks, and the
  ask limit by the last `X-Forwarded-For` address (this server listens on
  127.0.0.1 only, so every request comes through the proxy or from this
  computer). `web sessions [--log]` and `web sign-out --all | --session N`.
  The addresses and the sender are given on the command line each time,
  not stored, which is simpler and keeps them out of the database too.
  With `--read-only`, signing in still works and the novel stays
  unchanged.
- **N13.6** (done): [Running behind a reverse proxy](../guide/behind-a-proxy.md),
  a guide for Caddy with Certbot certificates. Putting it on the owner's
  server is a separate task.

## Open questions

These wait on the owner, and none of the work below starts a sender
before they are answered:

1. **Which sender for email:** a mail program on the server (`sendmail`
   or `msmtp` through a relay the owner already has), or a mail service's
   API (which one, and its account).
2. **SMS or WhatsApp now or later**, and with which provider, since each
   message costs money.
3. **One author only**, or also other people (an editor who may only
   read)? The design above has one author; more people would need roles.
4. **Session lengths:** 7 days idle and 30 days in all are proposals.

## Plan

The tasks, in order, are in the backlog under "Remote access" (N13.1 to
N13.6). Everything up to and including N13.3 can be built and tested
offline with the `outbox` sender; nothing is sent to a real address until
the owner answers question 1.
