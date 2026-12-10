//// Reads lines from standard input and writes them, numbered, to the file
//// named by the first argument. Exit codes: 0 done, 2 no argument, 3 the
//// file could not be written. Used by examples/check.sh.

import gleam/int
import gleam/io
import glust_fs
import glust_fs/process

pub fn main() {
  case process.arguments() {
    [path, ..] -> {
      let text = number_lines(1, "")
      case glust_fs.write_text(path, text) {
        Ok(Nil) -> io.println("wrote " <> path)
        Error(_) -> {
          io.println_error("cannot write " <> path)
          process.exit(3)
        }
      }
    }
    [] -> {
      io.println_error("usage: fs_demo FILE")
      process.exit(2)
    }
  }
}

fn number_lines(n: Int, done: String) -> String {
  case process.read_line() {
    Ok(line) -> number_lines(n + 1, done <> int.to_string(n) <> ": " <> line <> "\n")
    Error(Nil) -> done
  }
}
