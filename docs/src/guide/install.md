# Install and build

Status: built. Nabokov has no packaged release yet, so you build it from
source. This was checked on Linux (x86-64). macOS should work the same way
but has not been tried; Windows has not been tried.

## What you need

| Tool | Version | Why |
|---|---|---|
| Rust (`rustc`, `cargo`) | 1.97.1 | Glust turns Gleam into Rust; cargo builds it |
| Glust | commit `cc2d642` with the patches in `patches/glust/` | Compiles the Gleam code to Rust |
| Python 3 | any recent 3.x (checked with 3.13) | Only for the checks and doc scripts in `tools/` and `apps/nabokov/examples/` |
| mdBook | 0.5.4 | Only to build this book |

The repository's `.tool-versions` pins Rust and mdBook for asdf. If asdf
cannot install Rust on your machine, install 1.97.1 with rustup:
`tools/toolchain.sh` picks it up from `.tool-versions`.

SQLite needs nothing: the glue package `glust_sqlite` builds it into the
program (the `rusqlite` crate with `bundled`).

## 1. Build Glust with the local patches

```sh
git clone https://github.com/glust-ecosystem/glust
cd glust
git checkout cc2d642
git am path/to/nabokov/patches/glust/*.patch
cargo build --release
export PATH="$PWD/target/release:$PATH"
```

`glust --help` should now list `build` and `test`. The patches are listed in
[Local Glust patches](../glust/patches.md).

## 2. Build Nabokov

From the root of the Nabokov repository:

```sh
bash tools/build.sh
```

It turns `apps/nabokov` into Rust under `/tmp/glust-build/`, builds it in
release mode, and prints where the program is (by default
`/tmp/nabokov-target/release/nabokov`; set `NABOKOV_TARGET` to change the
folder). It also writes `nabokov.build-info` beside the program, with the
repository commit and the Glust commit that made it. The first build
downloads Rust crates, so it needs the network once; later builds work
offline.

Copy the program anywhere on your `PATH`. It is one file; it needs no
configuration file and no other files at run time.

## 3. Check the build

```sh
bash tools/test.sh
```

This runs everything: the Glust compatibility suite, the unit tests of each
package, and the end-to-end checks of the program and its MCP server. The
MCP checks use the official MCP Python SDK if it is installed and are
skipped otherwise. [The R1 release check](../validation/release-check.md)
builds from clean with no network.

## 4. First use

```sh
export NABOKOV_DB=~/novel.db
nabokov init        # makes the database and a first project, My novel
nabokov add --kind idea --title "The keeper's ledger" --content "The keeper writes the weather in a ledger nobody reads."
nabokov search ledger
```

While the database has one project, commands use it. Once you make a
second one (`nabokov project create lighthouse --name "The Lighthouse"`),
name the project with `--project` and its short name or its name, or with
`NABOKOV_PROJECT`. `nabokov project list` shows both names.

`nabokov help` lists every command. [The program](../nabokov/app.md) has a
longer tour, and [The MCP server](../nabokov/mcp.md) shows how to connect an
AI client.

## Build the book

```sh
mdbook build docs
```

The book is written to `docs/book/`.
