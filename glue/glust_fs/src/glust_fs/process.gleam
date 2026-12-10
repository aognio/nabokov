//// The running program: its arguments, environment, standard input and
//// exit code.

import glust_fs.{type FsError}

/// The command-line arguments, without the program's own name.
@external(erlang, "ports_glust_fs", "arguments")
pub fn arguments() -> List(String)

/// The value of an environment variable, or `Error(Nil)` if it is not set
/// or is not valid UTF-8.
@external(erlang, "ports_glust_fs", "get_env")
pub fn get_env(name: String) -> Result(String, Nil)

/// The program's working folder.
@external(erlang, "ports_glust_fs", "current_dir")
pub fn current_dir() -> Result(String, FsError)

/// One line from standard input, without its line ending.
/// `Error(Nil)` at the end of input.
@external(erlang, "ports_glust_fs", "read_line")
pub fn read_line() -> Result(String, Nil)

/// All of standard input that is left.
@external(erlang, "ports_glust_fs", "read_all_input")
pub fn read_all_input() -> Result(String, FsError)

/// Stop the program now with this exit code. Output already printed is
/// flushed.
@external(erlang, "ports_glust_fs", "exit")
pub fn exit(code: Int) -> Nil
