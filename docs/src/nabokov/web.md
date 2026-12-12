# The web pages

`nabokov serve` shows a repository in the browser. It is read-only: it opens
the database file read-only and answers only `GET`, so no page can change
anything. Built in milestone M3 (stories N7.1 to N7.6; see the
[roadmap](../guide/roadmap.md)).

```sh
nabokov serve --db novel.db            # http://127.0.0.1:8080/
nabokov serve --db novel.db --port 0   # any free port; the first line says which
nabokov serve --db novel.db --requests 3   # stop after three requests (scripts)
```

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

`REF` is what the command line takes: a number, an alias or a machine id.
`NAME` is the project name, percent-encoded (`The%20Saffron%20Table`).

Answers: 400 for a broken address or a bad choice (with the reason), 404 for
something that is not there, 405 for anything but `GET`.

## Safety

- It listens on 127.0.0.1 only, and there is no option to change that.
- There is no login. While it runs, any program or person on the same
  computer can read the projects. Stop it with Ctrl-C when you are done.
- Every piece of author text is HTML-escaped. Links are built from aliases
  and percent-encoded names, never from author text.
- The context inspector never includes private artifacts.
- See the [security model](../design/security.md).

## How it is built

`apps/nabokov/src/nabokov/web.gleam` has a pure part (`route`, and a
function per page that turns data into HTML) and a thin part, `handle`, that
reads the database through the same `service` functions as the command line
and the MCP server. The server is the `glust_http` glue package (Rust std, no
crate, one request at a time); its `glust_http/url` module does percent
encoding and HTML escaping, because Glust has no `gleam/uri` yet.

Tests: `apps/nabokov/test/web_test.gleam` calls `handle` with requests and
checks the pages; `apps/nabokov/examples/check.sh` starts the server on the
demo project and asks it for pages with curl, and checks that the database
file is the same afterwards.

## Not built yet

Pages that change the repository: create an artifact from a selection in a
conversation (N7.4) and reorder a composition (N7.5). They need a way to make
sure a change really comes from the author's own browser tab (for example a
token printed when the server starts, or a check of where the request came
from). That choice is still open.
