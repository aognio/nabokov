# glust_fs

Files, folders, standard input, arguments, environment and exit codes for
Glust programs. It uses only the Rust standard library.

```gleam
import glust_fs
import glust_fs/process

let assert Ok(dir) = glust_fs.make_temp_dir("demo_")
let path = glust_fs.join(dir, "note.txt")
let assert Ok(Nil) = glust_fs.write_text(path, "first line\n")
let assert Ok(text) = glust_fs.read_text(path)
case process.arguments() {
  [name, ..] -> io.println("hello " <> name)
  [] -> process.exit(2)
}
```

## `glust_fs`: files and folders

| Function | What it does |
|---|---|
| `read_text(path)`, `read_bytes(path)` | Whole file as `String` (must be UTF-8) or `BitArray`. |
| `write_text(path, text)`, `write_bytes(path, bits)` | Create or replace a file. |
| `append_text(path, text)` | Add to the end, creating the file if needed. |
| `kind(path)` | `File`, `Directory`, `Missing` or `Special`; follows links. |
| `list(path)` | Entry names in a folder, sorted. |
| `make_dirs(path)` | Create a folder and its parents; an existing folder is fine. |
| `delete_file(path)`, `delete_dir_all(path)` | Delete a file, or a folder with everything in it. |
| `rename(from, to)` | Move or rename. |
| `make_temp_dir(prefix)` | A new empty folder under the system's temporary folder. |
| `join(base, part)` | `base/part`. |

Errors are `FsError`: `NotFound(path)`, `AlreadyExists(path)`,
`PermissionDenied(path)`, `NotText(path)` or `Other(path, message)`.

## `glust_fs/process`: the running program

| Function | What it does |
|---|---|
| `arguments()` | Command-line arguments, without the program's name. |
| `get_env(name)` | `Ok(value)`, or `Error(Nil)` when unset. |
| `current_dir()` | The working folder. |
| `read_line()` | One line of standard input without its line ending; `Error(Nil)` at the end. |
| `read_all_input()` | The rest of standard input. |
| `exit(code)` | Flush output and stop with this exit code. |

Setting environment variables is left out on purpose: Rust marks it unsafe
in programs with threads.

## Tests

```sh
bash tools/glue-test.sh glust_fs
```

`test/` covers files and folders in a temporary folder and the environment.
`examples/check.sh` builds `examples/fs_demo` and checks standard input,
arguments, standard error and exit codes from outside the program.
