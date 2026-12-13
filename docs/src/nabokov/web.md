# The web pages

`nabokov serve` shows a repository in the browser. Two pages can also change
it: you can make an artifact from part of a message in an imported
conversation, and move the items of a composition up and down. Built in
milestone M3 (stories N7.1 to N7.6; see the [roadmap](../guide/roadmap.md)).

```sh
nabokov serve --db novel.db              # prints http://127.0.0.1:8080/?key=...
nabokov serve --db novel.db --port 0     # any free port; the first line says which
nabokov serve --db novel.db --read-only  # opens the file read-only; no page can change it
nabokov serve --db novel.db --requests 3 # stop after three requests (scripts)
```

Open the address that it prints, key included. The key is new each time the
server starts. Your browser keeps it in a cookie for that port, and the
address bar drops it. In a browser that has not opened the key address, the
pages can still be read, but the forms that change data are not shown.

## Pages

| Address | What it shows |
|---|---|
| `/` | Every project, with how many artifacts it has. |
| `/projects/NAME` | The project's artifacts. One form for search words, kind, canon, a tag (`facet:value`), sort (`number`, `title`, `updated`) and view (`list` or `cards`). |
| `/projects/NAME/artifacts/REF` | One artifact: its facts, text, links, where it came from, the compositions that hold it and its revisions. `?revision=N` shows an old text. |
| `/projects/NAME/sources` | The project's sources. |
| `/projects/NAME/sources/REF` | One source; for an imported conversation, its messages in order, each with an anchor (`#m3`) that "where it came from" links to. |
| `/projects/NAME/compositions` | The project's compositions. |
| `/projects/NAME/compositions/REF` | One composition read in order: contents, then each item's text as the composition shows it (pinned revision or latest), with notes. |
| `/projects/NAME/context` | The context inspector: for an objective and some artifacts, the package an agent would get, why each item is in it, and what was left out. |
| `/projects/NAME/timeline` | Dated artifacts and the periods of relationships and statements, earliest first. `?world=W` keeps one world, `?entity=REF` what concerns one entity. |
| `/projects/NAME/codex` | The entities. `?kind=K` keeps one kind, `?q=WORDS` finds a name, alias, historical name or external id. |
| `/projects/NAME/codex/REF` | One entity: kind, world, what it is based on, notes, other names, where it is mentioned, its current relationships and statements, and a link to its timeline. |
| `/projects/NAME/author` | The author model: preferences, intentions and constraints with their scope and revision, then removed ones with their reason, and whether AI tools may read private material. |
| `/projects/NAME/canon` | The approved artifacts, then every canon decision and refused change with who asked and why. |

`REF` is what the command line takes: a number, an alias or a machine id.
`NAME` is the project name, percent-encoded (`The%20Saffron%20Table`).

## Pages that change data

| Where | What it does |
|---|---|
| Under each message of a conversation (`/projects/NAME/sources/REF`) | "Make an artifact from part of this message": select some text in the message and the form opens with it, or paste it. Give a title and a kind and press **Make artifact**. The new artifact's text is the selected part, and its "where it came from" points to that message (N7.4). The part must appear exactly once in that message; otherwise nothing is made and the page says why. |
| Next to each item of a composition (`/projects/NAME/compositions/REF`) | Up and down arrows move the item one place (N7.5). If the composition changed since the page was shown (in another tab, or from the command line), nothing moves and the answer is 409: reload the page and try again. |
| The author model (`/projects/NAME/author`) | A form adds a preference, intention or constraint, with an optional scope. Under each item, "Change or remove" opens a form to change its kind, text or scope and one to remove it with a reason (N9.3). A change or removal from an out-of-date page gets 409, as for a move. Removed items cannot be changed. |

All are plain HTML forms that send a `POST`; after a change the browser is
sent to the new artifact, back to the composition, or to the item on the
author model page. Changes are recorded
with the actor `author`, as on the command line, so `history`, `doctor
--replay` and the event log see them.

Answers: 400 for a broken address, a bad choice or a bad form (with the
reason), 403 for a request without the key or from another site or host
name, 404 for something that is not there, 405 for a method that is not
answered (anything but `GET` and `POST`; with `--read-only`, anything but
`GET`), 409 for a move, change or removal from an out-of-date page, 415 for a form that is not
sent as a normal HTML form.

## Safety

- It listens on 127.0.0.1 only, and there is no option to change that.
- There is no login for reading. While it runs, any program or person on
  the same computer can read the projects. Stop it with Ctrl-C when you are
  done.
- A change needs the key. The server makes 32 random bytes from the
  operating system when it starts, prints them once in the address, and
  never stores them. A browser that opens that address gets the key in a
  cookie (`HttpOnly`, `SameSite=Strict`, named for the port), and the forms
  carry it too. A change is made only when both match, so a page on
  another web site cannot make one: it can send neither. The forms are only
  shown to a browser that already has the cookie, so another program that
  reads the pages does not learn the key.
- Every request must name the server's own host and port (`127.0.0.1:PORT`
  or `localhost:PORT`). This stops a web site that points its own name at
  127.0.0.1 (DNS rebinding) from reading the pages. A `POST` from a browser
  must also come from the same origin.
- Every answer tells the browser not to show the page inside another site
  (so the buttons cannot be hidden under something else), to load no
  scripts or styles from elsewhere, and to send forms only back to this
  server.
- The address with the key stays in the terminal and in the browser's
  history. Anyone who can read those can change the repository while this
  server runs; the next start makes a new key. Use `--read-only` when you
  only want to read.
- Every piece of author text is HTML-escaped. Links are built from aliases
  and percent-encoded names, never from author text.
- The context inspector never includes private artifacts.
- See the [security model](../design/security.md).

## How it is built

`apps/nabokov/src/nabokov/web.gleam` has a pure part (`route`, and a
function per page that turns data into HTML) and a thin part, `handle`, that
reads the database through the same `service` functions as the command line
and the MCP server. `serve_request` wraps it for the server: the host check,
the key, and the `POST` changes, which call `service.capture_with_spans`,
`service.change_composition` and the author model functions
(`record_author_item`, `change_author_item`, `remove_author_item`). The key comes from `glust_hash.random_hex`,
which reads `/dev/urandom` (Rust std has no stable random API), so the pages
that write work on Linux, macOS and the BSDs; elsewhere `serve` says so and
`--read-only` still works. The server is the `glust_http` glue package (Rust std, no
crate, one request at a time); its `glust_http/url` module does percent
encoding and HTML escaping, because Glust has no `gleam/uri` yet.

Tests: `apps/nabokov/test/web_test.gleam` calls `handle` and `serve_request`
with requests and checks the pages, the key, the refusals and the changes.
`apps/nabokov/examples/check.sh` starts the server twice on the demo project
and uses curl: once with `--read-only`, checking that the database file is
the same afterwards, and once with the key, with a cookie jar as a browser
would, checking each refusal, a new artifact from a selection, a move, a
move from an out-of-date page, and that `doctor --replay` passes afterwards.

## Remote mode

`serve --public-url https://HOST --sign-in-to ADDRESS --sender outbox` puts
every page behind a sign-in by a one-time link, for use behind a reverse
proxy that ends TLS. Instead of the printed key, each browser signs in: it
gets a session cookie (`__Host-nabokov_session`, Secure, HttpOnly,
SameSite=Lax) and every form carries a key made from that session. A POST
must come from the public origin, and every request must name the public
host. The only sender so far is the outbox, which writes links to a file
next to the database and sends nothing. The design, the threats and their
answers are in [Remote access and sign-in](../design/remote-access.md);
`check.sh` signs in through the outbox with curl and checks each refusal.

## Not built yet

Other changes from the browser (editing artifact text, tags, links, adding to a
composition, the privacy permission), and a sender that delivers sign-in
links to a real address (it waits on the owner's choice of mail program or
service).
