# Performance at 50,000 artifacts

NFR-008 asks that capturing, getting and searching each take under 100 ms on
a project of 50,000 artifacts. `tools/perf_check.py` checks it (task N6.3):

```sh
python3 -I tools/perf_check.py path/to/nabokov /tmp/perf50k 50000
```

It creates a new database in the folder, generates the artifacts through MCP
in batches of 50, and then times each operation 30 times in two ways:

- **command line**, as a person types it. The time includes starting the
  program and opening the database.
- **MCP**, as an agent calls it, in one open session. The time is the
  request only.

The text comes from a fixed seed and a small invented vocabulary (20 to 120
words per artifact, two tags each). It is not from any manuscript. The
"common word" matches 42,382 of the 50,060 artifacts; a "rare word" matches
one.

## Result

2026-12-11 at 17:20 UTC. Release build, Glust with patches 0001 to 0044,
`rustc 1.97.1`, a 4-core 2.1 GHz Xeon cloud machine. 50,060 artifacts, a
217 MB database, generated in 56 seconds (897 per second).

| Operation | Through | Median ms | 95th percentile ms | Slowest ms | Under 100 ms? |
|---|---|---|---|---|---|
| capture | MCP | 1.9 | 3.0 | 7.0 | yes |
| get | MCP | 0.7 | 1.0 | 2.4 | yes |
| search, rare word | MCP | 1.0 | 1.2 | 1.3 | yes |
| search, common word | MCP | 43.8 | 51.0 | 51.9 | yes |
| capture | command line | 6.1 | 9.0 | 12.8 | yes |
| get | command line | 3.1 | 3.5 | 5.3 | yes |
| search, rare word | command line | 3.7 | 4.6 | 5.3 | yes |
| search, common word | command line | 47.4 | 66.5 | 67.9 | yes |

All eight are under 100 ms at the 95th percentile. On the same database,
`nabokov doctor` (every check) takes 0.9 s and `nabokov doctor --replay`
(rebuild everything from the event log) takes 19 s.

## What it took

The first runs, at 2,000 and then 10,000 artifacts, were far over the target.
The causes and fixes:

| Problem | Before | After | Fix |
|---|---|---|---|
| Listing artifacts, 2,060 of them | 8.5 s | 62 ms | Native list functions instead of hand-written loops |
| Revision diff, 2,000 lines | 69.6 s | 33 ms | A new diff (common ends, Myers on small parts, unique-line anchors on large ones) |
| Chat import, 500 messages | 4.1 s, 3.1 GB | 0.34 s, 235 MB | Native list functions in the parser |
| Search for a common word, 50,000 | 918 ms at 10,000 | 44 ms | Results are limited (below) and the rest is counted with a cap |
| Capture, 50,000 | 39 ms, growing | 1.9 ms | An index for the duplicate check, and a table that finds an artifact's search row |
| `doctor`, 50,000 | over 6 minutes | 0.9 s | An index on the event log |
| `doctor --replay`, 50,000 | over 2 minutes | 19 s | Fold each artifact's events on its own; compare values, not their JSON text |

The list problems come from how Glust builds Gleam lists: a list is a Rust
vector, and every use of a variable copies it. A loop written as
`[x, ..rest]` copies the rest of the list at each step. Nabokov's code walks
lists only with standard library functions, which run natively. See
[Local Glust patches](../glust/patches.md) for the two Glust bugs fixed on
the way (patches 0043 and 0044).

## Search limits

Search returns the best 50 hits by default. The command line takes
`--limit N` and the MCP tool `artifact_search` takes `limit`, from 1 to
1000. Both say how many more match ("2 more not shown (4 match)"); they stop
counting at 1001 and then say "over 1000 match". The `total` field of the
MCP result is the same count.

## Limits of this check

- It is one machine. A slower laptop will be slower; the common-word search
  has the least room, at about half the target.
- A search with filters (`--kind`, `--tag`, dates) still reads every hit
  before it filters, so a common word with a filter is slower than the table
  shows.
- Building a context package (`context.choose`) is not timed. It renders the
  package once per candidate, so it grows with the square of the number of
  candidates. This is a follow-up.
- `doctor --replay` is a maintenance check, not an interactive one, so it
  has no target. Most of its 19 s is Glust copying lists; it would fall with
  the Glust change "move a value on its last use" (Glust task G0.31).
