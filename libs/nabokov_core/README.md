# nabokov_core

Nabokov's domain and use cases, in pure Gleam. No files, no database, no
clock: the app passes in the time, new ids and content hashes, and stores
what the core returns. That keeps every rule testable in milliseconds.

| Module | What it holds |
|---|---|
| `kinds` | Artifact kinds, epistemic and canon status, actors |
| `ids` | Six-digit human numbers, aliases like `SCN-000184`, references |
| `dates` | Fuzzy dates (`~2017`, `2016..2018`, `before 2018-06`) |
| `artifact` | Capture, revise, classify, canon decisions, tags, details |
| `details` | Subtype, importance, language, editorial status and custom JSON metadata (at most 4096 bytes) |
| `filter` | Which artifacts a list or search keeps (kind, tags, canon, dates) |
| `link` | Typed links between artifacts, unlinking, related artifacts by depth |
| `source` | Sources (books, articles, interviews...) with their own `SRC-` numbers |
| `event` | Domain events and the command context |
| `json` | A small JSON value and encoder for event payloads |
| `text` | Small text helpers |

Rules the core enforces: titles are trimmed and limited to 200
characters; the author's text is kept exactly as written; reclassifying
never changes the machine id or the human number; only the author can
approve, reject or supersede canon.

Run the tests from the repo root: `bash tools/glue-test.sh libs/nabokov_core`.
