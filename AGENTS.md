# Notes for agents working in this repo

- **How to build software here:** read [`ENGINEERING.md`](ENGINEERING.md), the
  owner's engineering doctrine. Apply it in proportion to the task.
- **Working memory:** `.development/` (devnotes). Start with
  `.development/STATUS.md`, then `MEMORY.md` and `TASKS.md`. It is its own git
  repo on `main` and is ignored by this repo.
- **Layout:** see [`README.md`](README.md). `apps/` is Nabokov, `glue/` is the
  glue layer (Gleam packages over Rust crates), `tools/` is tooling, `docs/`
  is the mdBook.
- **Words:** a *Rust port* is a Glust FFI file (`ports/ports_*.rs`); an
  *outbound port* is an interface the core owns. Say which one you mean.

## Commands

Toolchains come from `.tool-versions` through asdf.

```sh
glust build --path apps/nabokov        # build a package
glust test --path <package>            # run test/*_test functions
bash tools/glust-compat/run.sh         # Glust compatibility suite
asdf exec mdbook build docs            # build the book (output is ignored)
```

## Rules

- This repo has no remote. Push nothing; open no pull requests.
- Write every difficulty with Glust, Gleam or devnotes as a note in
  `.development/notes/`.
- Demo content is synthetic. Never commit the author's own manuscript.
- No secrets in the repo or in `.development/`.
