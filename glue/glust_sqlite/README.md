# glust_sqlite

SQLite for Glust programs, over [rusqlite](https://crates.io/crates/rusqlite)
with SQLite compiled in (the `bundled` feature, which includes FTS5).

```gleam
import glust_sqlite.{Int, Text}

let assert Ok(db) = glust_sqlite.open("notes.db")
let assert Ok(Nil) = glust_sqlite.execute_batch(db, "CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL);")
let assert Ok(_) =
  glust_sqlite.transaction(db, fn(tx) {
    glust_sqlite.execute(tx, "INSERT INTO notes (title) VALUES (?)", [Text("first")])
  })
let assert Ok(rows) = glust_sqlite.query(db, "SELECT id, title FROM notes", [])
// rows == [[Int(1), Text("first")]]
```

## API

| Function | What it does |
|---|---|
| `open(path)` | Opens or creates a database. Files use WAL; `":memory:"` is private and in memory. Foreign keys are on. |
| `open_read_only(path)` | Opens an existing file without writing to it, for example to check a backup: no file is created, the journal mode stays as it is, and statements that write fail. |
| `close(connection)` | Closes it. Using it afterwards is an error. |
| `execute(connection, sql, with: params)` | One statement with `?` parameters; returns the rows changed. |
| `execute_batch(connection, sql)` | Several statements without parameters, for a schema. |
| `query(connection, sql, with: params)` | Rows as `List(List(Value))`, columns in order. |
| `transaction(connection, body)` | Commits when `body` returns `Ok`, rolls back when it returns `Error`. |

`Value` is `Null`, `Int(Int)`, `Float(Float)`, `Text(String)` or
`Blob(BitArray)`. Errors are `SqlError(message)` with SQLite's own text.

## Limits

- A `Connection` is an id into a table kept by the Rust port, because a
  Gleam type cannot hold a Rust value. It works only on the thread that
  opened it.
- A panic inside `transaction`'s body does not roll back; return `Error`
  instead.
- Rows are lists, not tuples or records: decode them in the app.

## Tests

```sh
bash tools/glue-test.sh glust_sqlite
```

They cover every value type, commit, rollback (on `Error` and on a failed
statement), FTS5 `MATCH`, foreign keys, bad SQL, closed connections and WAL.
