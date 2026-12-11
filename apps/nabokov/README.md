# nabokov (the program)

The command-line shell around `libs/nabokov_core`. It reads the command,
does the I/O (clock, ids, hashes, SQLite) and calls the pure core. It has no
Rust code of its own: every crate is reached through a glue package.

| Module | Job |
|---|---|
| `nabokov` | Commands, output, exit codes (0 done, 1 refused, 2 usage, 3 storage) |
| `nabokov/args` | `--flag value` parsing |
| `nabokov/store` | SQLite: projects, artifacts, revisions, links, sources, search with snippets, append-only events |
| `nabokov/schema` | Migrations (0001 tables and events, 0002 who made each revision, 0003 links, 0004 sources) |
| `nabokov/mcp` | `nabokov mcp`: the MCP server on stdio (the book page "The MCP server") |
| `nabokov/search_query` | Makes the author's words safe for SQLite full-text search |

Try it (synthetic text only):

```sh
glust build --path apps/nabokov && (cd apps/nabokov/.glust && cargo build)
export NABOKOV_DB=/tmp/demo.db NABOKOV_PROJECT=Demo
nabokov init && nabokov project create Demo
nabokov add --kind idea --title "The lighthouse keeper" --content "A keeper who collects lost letters." --tag theme:loss
nabokov classify 1 scene_draft
nabokov canon SCN-000001 approved --reason "keep it"
nabokov search letters
nabokov list --tag theme:loss --canon approved
nabokov revise 1 --content "A keeper who answers lost letters."
nabokov history 1 && nabokov show 1 1
nabokov add --kind scene_draft --title "Harbour" --content "The ferry came in late."
nabokov link 1 expands 2 --note "same evening"
nabokov related 2 --depth 2
nabokov source add --type book --title "A Synthetic Atlas" --date 1955
nabokov source get SRC-000001
nabokov list --historical 2017
nabokov events --artifact 1
nabokov untag 1 theme:loss && nabokov tags --facet character
nabokov set 1 --importance high --editorial drafted --language es-PE --metadata '{"pov":"Vera"}'
nabokov set 1 --language ""   # an empty value clears a detail
nabokov doctor
nabokov backup nabokov-2026-12-11.db
nabokov restore nabokov-2026-12-11.db --force   # keeps the old file
```

`bash apps/nabokov/examples/demo.sh` builds a small made-up project and
prints each command with its output.

`bash apps/nabokov/examples/check.sh` runs all commands against a fresh
database and checks the results.
