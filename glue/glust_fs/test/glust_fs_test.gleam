import glust_fs.{Directory, File, Missing, NotFound, NotText}
import glust_fs/process

fn temp(name: String) -> String {
  let assert Ok(dir) = glust_fs.make_temp_dir("glust_fs_" <> name <> "_")
  dir
}

pub fn write_then_read_text_test() {
  let dir = temp("text")
  let path = glust_fs.join(dir, "note.txt")
  let assert Ok(Nil) = glust_fs.write_text(path, "Vera, 1925\nnaïve 🦋\n")
  let assert Ok("Vera, 1925\nnaïve 🦋\n") = glust_fs.read_text(path)
  let assert Ok(Nil) = glust_fs.write_text(path, "replaced")
  let assert Ok("replaced") = glust_fs.read_text(path)
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
}

pub fn append_creates_then_adds_test() {
  let dir = temp("append")
  let path = glust_fs.join(dir, "log.txt")
  let assert Ok(Nil) = glust_fs.append_text(path, "one\n")
  let assert Ok(Nil) = glust_fs.append_text(path, "two\n")
  let assert Ok("one\ntwo\n") = glust_fs.read_text(path)
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
}

pub fn bytes_round_trip_and_not_text_test() {
  let dir = temp("bytes")
  let path = glust_fs.join(dir, "data.bin")
  let assert Ok(Nil) = glust_fs.write_bytes(path, <<0, 159, 146, 150, 255>>)
  let assert Ok(<<0, 159, 146, 150, 255>>) = glust_fs.read_bytes(path)
  let assert Error(NotText(p)) = glust_fs.read_text(path)
  let assert True = p == path
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
}

pub fn missing_file_is_not_found_test() {
  let dir = temp("missing")
  let path = glust_fs.join(dir, "nope.txt")
  let assert Error(NotFound(p)) = glust_fs.read_text(path)
  let assert True = p == path
  let assert Error(NotFound(_)) = glust_fs.delete_file(path)
  let assert Missing = glust_fs.kind(path)
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
}

pub fn folders_list_sorted_test() {
  let dir = temp("list")
  let assert Ok(Nil) = glust_fs.make_dirs(glust_fs.join(dir, "chapters/one"))
  let assert Ok(Nil) = glust_fs.make_dirs(glust_fs.join(dir, "chapters/one"))
  let assert Ok(Nil) = glust_fs.write_text(glust_fs.join(dir, "b.txt"), "")
  let assert Ok(Nil) = glust_fs.write_text(glust_fs.join(dir, "a.txt"), "")
  let assert Ok(["a.txt", "b.txt", "chapters"]) = glust_fs.list(dir)
  let assert Directory = glust_fs.kind(glust_fs.join(dir, "chapters"))
  let assert File = glust_fs.kind(glust_fs.join(dir, "a.txt"))
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
  let assert Missing = glust_fs.kind(dir)
}

pub fn rename_moves_file_test() {
  let dir = temp("rename")
  let from = glust_fs.join(dir, "draft.txt")
  let to = glust_fs.join(dir, "final.txt")
  let assert Ok(Nil) = glust_fs.write_text(from, "text")
  let assert Ok(Nil) = glust_fs.rename(from, to)
  let assert Missing = glust_fs.kind(from)
  let assert Ok("text") = glust_fs.read_text(to)
  let assert Ok(Nil) = glust_fs.delete_dir_all(dir)
}

pub fn temp_dirs_are_new_test() {
  let a = temp("same")
  let b = temp("same")
  let assert True = a != b
  let assert Ok([]) = glust_fs.list(a)
  // Writing to a folder's path fails; the kind of error differs by system.
  let assert Error(_) = glust_fs.write_text(a, "x")
  let assert Ok(Nil) = glust_fs.delete_dir_all(a)
  let assert Ok(Nil) = glust_fs.delete_dir_all(b)
}

pub fn environment_test() {
  let assert Ok(home) = process.get_env("PATH")
  let assert True = home != ""
  let assert Error(Nil) = process.get_env("GLUST_FS_SURELY_NOT_SET_42")
  let assert Ok(dir) = process.current_dir()
  let assert Directory = glust_fs.kind(dir)
}

pub fn arguments_are_a_list_test() {
  // The test runner passes no arguments of its own to the program.
  let _ = process.arguments()
  Nil
}
