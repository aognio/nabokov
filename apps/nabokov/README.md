# nabokov (the program)

The command-line shell around `libs/nabokov_core`. It reads the command,
does the I/O (clock, ids, hashes, SQLite) and calls the pure core. It has no
Rust code of its own: every crate is reached through a glue package.

| Module | Job |
|---|---|
| `nabokov` | Commands, output, exit codes (0 done, 1 refused, 2 usage, 3 storage) |
| `nabokov/args` | `--flag value` parsing |
| `nabokov/store` | SQLite: projects, artifacts, revisions, search, append-only events |
| `nabokov/schema` | Migrations |

Try it (synthetic text only):

```sh
glust build --path apps/nabokov && (cd apps/nabokov/.glust && cargo build)
export NABOKOV_DB=/tmp/demo.db NABOKOV_PROJECT=Demo
nabokov init && nabokov project create Demo
nabokov add --kind idea --title "The lighthouse keeper" --content "A keeper who collects lost letters." --tag theme:loss
nabokov classify 1 scene_draft
nabokov canon SCN-000001 approved --reason "keep it"
nabokov search letters
```

`bash apps/nabokov/examples/check.sh` runs all commands against a fresh
database and checks the results.
