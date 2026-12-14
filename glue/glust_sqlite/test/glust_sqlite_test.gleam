import glust_sqlite.{Blob, Float, Int, Null, SqlError, Text}
import gleam/string

fn setup() -> glust_sqlite.Connection {
  let assert Ok(db) = glust_sqlite.open(":memory:")
  let assert Ok(Nil) =
    glust_sqlite.execute_batch(
      db,
      "CREATE TABLE notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, score REAL, data BLOB, extra TEXT);",
    )
  db
}

fn count(db: glust_sqlite.Connection) -> Int {
  let assert Ok([[Int(n)]]) = glust_sqlite.query(db, "SELECT count(*) FROM notes", [])
  n
}

pub fn insert_and_query_all_types_test() {
  let db = setup()
  let assert Ok(1) =
    glust_sqlite.execute(
      db,
      "INSERT INTO notes (title, score, data, extra) VALUES (?, ?, ?, ?)",
      [Text("Gödel 🦋"), Float(0.25), Blob(<<1, 2, 255>>), Null],
    )
  let assert Ok(rows) =
    glust_sqlite.query(db, "SELECT id, title, score, data, extra FROM notes WHERE title = ?", [
      Text("Gödel 🦋"),
    ])
  let assert True = rows == [[Int(1), Text("Gödel 🦋"), Float(0.25), Blob(<<1, 2, 255>>), Null]]
}

pub fn rollback_leaves_no_rows_test() {
  let db = setup()
  let assert Error(SqlError("stop")) =
    glust_sqlite.transaction(db, fn(tx) {
      let assert Ok(1) = glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("a")])
      Error(SqlError("stop"))
    })
  let assert 0 = count(db)
}

pub fn commit_keeps_rows_test() {
  let db = setup()
  let assert Ok("done") =
    glust_sqlite.transaction(db, fn(tx) {
      let assert Ok(1) = glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("a")])
      let assert Ok(1) = glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("b")])
      Ok("done")
    })
  let assert 2 = count(db)
}

pub fn failed_statement_inside_transaction_rolls_back_test() {
  let db = setup()
  let assert Error(SqlError(_)) =
    glust_sqlite.transaction(db, fn(tx) {
      let assert Ok(1) = glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("a")])
      // NOT NULL constraint fails.
      glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Null])
    })
  let assert 0 = count(db)
}

pub fn fts5_query_test() {
  let db = setup()
  let assert Ok(Nil) =
    glust_sqlite.execute_batch(db, "CREATE VIRTUAL TABLE fragments USING fts5(body);")
  let assert Ok(_) =
    glust_sqlite.execute(db, "INSERT INTO fragments (body) VALUES (?), (?), (?)", [
      Text("the river at dawn"),
      Text("a letter from Vera"),
      Text("dawn again, by the river"),
    ])
  let assert Ok(rows) =
    glust_sqlite.query(db, "SELECT body FROM fragments WHERE fragments MATCH ? ORDER BY rank", [
      Text("river AND dawn"),
    ])
  let assert 2 = list_length(rows)
}

pub fn foreign_keys_are_enforced_test() {
  let db = setup()
  let assert Ok(Nil) =
    glust_sqlite.execute_batch(
      db,
      "CREATE TABLE tags (note_id INTEGER NOT NULL REFERENCES notes(id), tag TEXT);",
    )
  let assert Error(SqlError(message)) =
    glust_sqlite.execute(db, "INSERT INTO tags (note_id, tag) VALUES (?, ?)", [Int(99), Text("x")])
  let assert True = message == "FOREIGN KEY constraint failed"
}

pub fn bad_sql_is_an_error_test() {
  let db = setup()
  let assert Error(SqlError(_)) = glust_sqlite.query(db, "SELEC nonsense", [])
}

pub fn closed_connection_is_an_error_test() {
  let db = setup()
  let assert Ok(Nil) = glust_sqlite.close(db)
  let assert Error(SqlError(_)) = glust_sqlite.query(db, "SELECT 1", [])
  let assert Error(SqlError(_)) = glust_sqlite.close(db)
}

pub fn file_database_uses_wal_test() {
  let assert Ok(db) = glust_sqlite.open("/tmp/glust_sqlite_wal_test.db")
  let assert Ok([[Text("wal")]]) = glust_sqlite.query(db, "PRAGMA journal_mode", [])
  let assert Ok(Nil) = glust_sqlite.close(db)
}

pub fn open_read_only_does_not_write_test() {
  let path = "/tmp/glust_sqlite_read_only_test.db"
  let assert Ok(db) = glust_sqlite.open(path)
  let assert Ok(_) = glust_sqlite.query(db, "PRAGMA journal_mode = DELETE", [])
  let assert Ok(Nil) = glust_sqlite.execute_batch(db, "DROP TABLE IF EXISTS t; CREATE TABLE t (x INTEGER);")
  let assert Ok(1) = glust_sqlite.execute(db, "INSERT INTO t (x) VALUES (?)", [Int(7)])
  let assert Ok(Nil) = glust_sqlite.close(db)

  let assert Ok(copy) = glust_sqlite.open_read_only(path)
  let assert Ok([[Text("delete")]]) = glust_sqlite.query(copy, "PRAGMA journal_mode", [])
  let assert Ok([[Int(7)]]) = glust_sqlite.query(copy, "SELECT x FROM t", [])
  let assert Error(SqlError(_)) = glust_sqlite.execute(copy, "INSERT INTO t (x) VALUES (8)", [])
  let assert Ok(Nil) = glust_sqlite.close(copy)
}

pub fn open_read_only_does_not_create_a_file_test() {
  let assert Error(SqlError(_)) = glust_sqlite.open_read_only("/tmp/glust_sqlite_no_such_dir/none.db")
  let assert Error(SqlError(_)) = glust_sqlite.open_read_only("/tmp/glust_sqlite_never_created.db")
}

fn list_length(items: List(a)) -> Int {
  case items {
    [] -> 0
    [_, ..rest] -> 1 + list_length(rest)
  }
}

pub fn library_version_is_three_numbers_test() {
  let assert Ok(version) = glust_sqlite.library_version()
  let assert [major, _, _] = string.split(version, ".")
  let assert "3" = major
}

pub fn inner_rollback_keeps_outer_rows_test() {
  let db = setup()
  let assert Ok(Nil) =
    glust_sqlite.transaction(db, fn(tx) {
      let assert Ok(_) = glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("outer")])
      // The inner body runs (an outer BEGIN used to refuse a second one).
      let assert Error(SqlError("undo the inner part")) =
        glust_sqlite.transaction(tx, fn(inner) {
          let assert Ok(_) = glust_sqlite.execute(inner, "INSERT INTO notes (title) VALUES (?)", [Text("inner")])
          Error(SqlError("undo the inner part"))
        })
      Ok(Nil)
    })
  let assert Ok([[Text("outer")]]) = glust_sqlite.query(db, "SELECT title FROM notes", [])
}

pub fn outer_rollback_undoes_a_committed_inner_transaction_test() {
  let db = setup()
  let assert Error(_) =
    glust_sqlite.transaction(db, fn(tx) {
      let assert Ok(_) =
        glust_sqlite.transaction(tx, fn(inner) {
          glust_sqlite.execute(inner, "INSERT INTO notes (title) VALUES (?)", [Text("inner")])
        })
      Error(SqlError("undo everything"))
    })
  let assert Ok([[Int(0)]]) = glust_sqlite.query(db, "SELECT count(*) FROM notes", [])
}
