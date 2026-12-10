//// Files and folders. Paths are strings; relative paths start from the
//// program's working folder.

/// Why a file operation failed. `path` is the path the operation was given.
pub type FsError {
  NotFound(path: String)
  AlreadyExists(path: String)
  PermissionDenied(path: String)
  /// Not valid UTF-8 where text was expected.
  NotText(path: String)
  Other(path: String, message: String)
}

/// What a path points to.
pub type Kind {
  File
  Directory
  Missing
  /// A symbolic link is followed; this is something else, like a socket.
  Special
}

@external(erlang, "ports_glust_fs", "read_text")
pub fn read_text(path: String) -> Result(String, FsError)

@external(erlang, "ports_glust_fs", "read_bytes")
pub fn read_bytes(path: String) -> Result(BitArray, FsError)

/// Create or replace a file.
@external(erlang, "ports_glust_fs", "write_text")
pub fn write_text(path: String, contents: String) -> Result(Nil, FsError)

/// Create or replace a file.
@external(erlang, "ports_glust_fs", "write_bytes")
pub fn write_bytes(path: String, contents: BitArray) -> Result(Nil, FsError)

/// Add to the end of a file, creating it if needed.
@external(erlang, "ports_glust_fs", "append_text")
pub fn append_text(path: String, contents: String) -> Result(Nil, FsError)

/// Follows symbolic links.
@external(erlang, "ports_glust_fs", "kind")
pub fn kind(path: String) -> Kind

/// The names (not paths) of the entries in a folder, sorted.
@external(erlang, "ports_glust_fs", "list")
pub fn list(path: String) -> Result(List(String), FsError)

/// Create a folder and any missing parents. An existing folder is fine.
@external(erlang, "ports_glust_fs", "make_dirs")
pub fn make_dirs(path: String) -> Result(Nil, FsError)

@external(erlang, "ports_glust_fs", "delete_file")
pub fn delete_file(path: String) -> Result(Nil, FsError)

/// Delete a folder and everything in it.
@external(erlang, "ports_glust_fs", "delete_dir_all")
pub fn delete_dir_all(path: String) -> Result(Nil, FsError)

/// Move or rename a file or folder, replacing a file at `to`.
@external(erlang, "ports_glust_fs", "rename")
pub fn rename(from: String, to: String) -> Result(Nil, FsError)

/// Make a new, empty folder under the system's temporary folder, with a
/// name starting with `prefix`, and return its path.
@external(erlang, "ports_glust_fs", "make_temp_dir")
pub fn make_temp_dir(prefix: String) -> Result(String, FsError)

/// Join two path parts with the system's separator.
pub fn join(base: String, part: String) -> String {
  case base {
    "" -> part
    _ -> base <> "/" <> part
  }
}
