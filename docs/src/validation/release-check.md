# R1 release check

`tools/release-check.sh` runs the 15 steps of the first release (spec §41)
and checks each one (task N6.2, FR-REL-001 to 003):

```sh
bash tools/release-check.sh
```

It builds Nabokov from the Gleam source into an empty folder, then uses the
new executable on a new database: a project, an imported conversation,
artifacts with tags and details, a source span, links, revisions, search,
MCP, a context package, an export, and `doctor --replay` at the end. MCP is
checked with plain JSON-RPC from the Python standard library
(`tools/release_mcp.py`), so no MCP SDK is needed.

Where `unshare -rn` works (Linux), the script runs itself again in a
namespace with no network, so nothing can reach an AI provider or the
internet (FR-REL-002). Cargo runs with `CARGO_NET_OFFLINE=true`, so the
Rust crates must already be in Cargo's cache. On a system without
`unshare`, the first line says the network is on.

The script is not part of `tools/test.sh`, because it builds from clean.
Set `CARGO_TARGET_DIR` to reuse an earlier Rust build.

## A run

2026-12-11 at 12:22 UTC, monorepo commit `78775a0` plus this script, Glust
at patch 0042, `rustc 1.97.1`. It took 73 seconds, most of it the release
build. The output, copied from the run:

```text
rust: rustc 1.97.1 (8bab26f4f 2026-07-14)
network: off

step 1. Compile Nabokov from Gleam source through Glust
ok    glust build --release
ok    Rust generated from the Gleam modules

step 2. Produce a native executable
ok    executable exists
ok    native machine code
ok    it runs

step 3. Initialize an SQLite database
ok    init
ok    it is SQLite

step 4. Create a literary project
ok    project create

step 5. Import a conversation
ok    conversation imported as a source
ok    with its 5 messages

step 6. Create multiple independent creative artifacts
ok    four artifacts of four kinds

step 7. Assign stable identifiers
ok    number, alias and id name the same artifact

step 8. Attach metadata
ok    tags, details and free metadata kept
ok    fictional date kept

step 9. Preserve source references
ok    the span quotes the message

step 10. Create relationships between artifacts
ok    related, two steps out

step 11. Revise an artifact without destroying its history
ok    three revisions
ok    revision 1 unchanged
ok    the change is visible

step 12. Search the repository
ok    full-text search
ok    search reaches the imported conversation

step 13. Retrieve artifacts through MCP
ok    MCP artifact_get SCN-000003: The first course
ok    MCP artifact_search 'kitchen': SCN-000003

step 14. Construct a useful context package
ok    has the scene, what it came from and the constraint
ok    within its token budget

step 15. Export the project
ok    manifest hashes match the files
ok    an artifact reads as Markdown

ok    doctor --replay on the finished database

release check: all 15 steps pass
```
