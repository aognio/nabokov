# Contributing

Status: these are the working rules of the repository today. It has no
public remote yet and no license, so it does not take outside contributions
until the owner decides both.

## Before you change anything

- Read [`ENGINEERING.md`](../engineering.md), the owner's engineering
  doctrine, and apply it in proportion to the change.
- Read [Architecture](../architecture/overview.md). In short: the rules of
  Nabokov live in `libs/nabokov_core`, which is pure Gleam with no I/O;
  `apps/nabokov` is a thin shell that does the I/O; everything that touches
  a Rust crate is a glue package in `glue/`.
- Build and test as in [Install and build](install.md).

## How a change is made

1. **Test first.** Write the test that shows the problem or the new
   behaviour, and see it fail. Domain rules get a unit test in the core
   (`libs/nabokov_core/test/`); what the user sees gets an end-to-end check
   in `apps/nabokov/examples/check.sh`; MCP behaviour gets a check in
   `apps/nabokov/examples/mcp_check.py`.
2. **Make the smallest change** that makes it pass.
3. **Run everything:** `bash tools/test.sh` must end with no failures.
4. **Keep the docs true.** A page that describes a feature says whether it
   is built or planned. Two pages are made by scripts and checked against
   the program, so regenerate them when you change what they show:

   ```sh
   python3 -I apps/nabokov/examples/mcp_tool_docs.py path/to/nabokov > docs/src/nabokov/mcp-tools.md
   python3 -I apps/nabokov/examples/schema_doc.py path/to/nabokov > docs/src/nabokov/schema.md
   ```

5. **A schema change is a new migration** in
   `apps/nabokov/src/nabokov/schema.gleam`. Never edit a migration that has
   shipped; add the next one.

## Glust bugs

Nabokov is also a test of Glust. When Glust gets something wrong:

1. Make the smallest Gleam program that shows it, as a case in
   `tools/glust-compat/cases/` (`gleam.toml`, `src/` and `expected.txt`;
   add `expected_stderr.txt` when standard error must match too, and
   `expected_exit.txt` when the program is meant to stop with a crash).
2. Fix Glust with the smallest general change, with a regression test in
   Glust that fails before the fix.
3. Save the fix as the next patch in `patches/glust/`
   (`git format-patch`), and add a line to
   [Local Glust patches](../glust/patches.md).
4. Do not work around a Glust bug in Nabokov without a note that says so.

## Content

- Examples, tests and the demo project use invented text only. Never
  commit an author's own manuscript or private notes.
- No secrets anywhere: no API keys, passwords or tokens.

## Commits

One change per commit, with a message that says what changed and why.
Nothing is pushed: the repository has no remote until the owner decides
where the code lives.
