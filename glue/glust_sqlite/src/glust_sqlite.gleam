//// SQLite databases: open, run statements with parameters, query rows, and
//// group statements in transactions.
////
//// A `Connection` is a handle to a connection kept by the Rust port. Use it
//// only on the thread that opened it, and close it when done.

pub opaque type Connection {
  Connection(id: Int)
}

/// A value in a parameter or a result row.
pub type Value {
  Null
  Int(Int)
  Float(Float)
  Text(String)
  Blob(BitArray)
}

/// What went wrong, as SQLite reports it.
pub type SqlError {
  SqlError(message: String)
}

@external(erlang, "ports_glust_sqlite", "open")
fn port_open(path: String) -> Result(Int, String)

@external(erlang, "ports_glust_sqlite", "open_read_only")
fn port_open_read_only(path: String) -> Result(Int, String)

@external(erlang, "ports_glust_sqlite", "close")
fn port_close(id: Int) -> Result(Nil, String)

@external(erlang, "ports_glust_sqlite", "execute")
fn port_execute(id: Int, sql: String, params: List(Value)) -> Result(Int, String)

@external(erlang, "ports_glust_sqlite", "execute_batch")
fn port_execute_batch(id: Int, sql: String) -> Result(Nil, String)

@external(erlang, "ports_glust_sqlite", "query")
fn port_query(
  id: Int,
  sql: String,
  params: List(Value),
) -> Result(List(List(Value)), String)

/// Open a database file, creating it if needed. `":memory:"` opens a private
/// in-memory database. Files use WAL journaling; foreign keys are enforced.
pub fn open(path: String) -> Result(Connection, SqlError) {
  case port_open(path) {
    Ok(id) -> Ok(Connection(id))
    Error(message) -> Error(SqlError(message))
  }
}

/// Open an existing database file without writing to it, for example to
/// check a backup. No file is created, the journal mode is left as it is, and
/// statements that write fail with an error.
pub fn open_read_only(path: String) -> Result(Connection, SqlError) {
  case port_open_read_only(path) {
    Ok(id) -> Ok(Connection(id))
    Error(message) -> Error(SqlError(message))
  }
}

/// Close a connection. Using it afterwards is an error.
pub fn close(connection: Connection) -> Result(Nil, SqlError) {
  wrap(port_close(connection.id))
}

/// Run one statement with `?` parameters. Returns the number of rows changed.
pub fn execute(
  connection: Connection,
  sql: String,
  with params: List(Value),
) -> Result(Int, SqlError) {
  wrap(port_execute(connection.id, sql, params))
}

/// Run several statements separated by `;`, without parameters (for
/// example a schema).
pub fn execute_batch(connection: Connection, sql: String) -> Result(Nil, SqlError) {
  wrap(port_execute_batch(connection.id, sql))
}

/// Run a query with `?` parameters. Each row is a list of values, in column
/// order.
pub fn query(
  connection: Connection,
  sql: String,
  with params: List(Value),
) -> Result(List(List(Value)), SqlError) {
  wrap(port_query(connection.id, sql, params))
}

/// Run `body` inside a transaction: commit if it returns `Ok`, roll back if
/// it returns `Error`. A panic inside `body` does not roll back.
///
/// Transactions nest. Inside another transaction this one is a savepoint: an
/// `Error` undoes only what `body` did, and nothing is saved until the
/// outermost transaction commits. So a caller can run several functions that
/// each use `transaction` as one unit.
pub fn transaction(
  connection: Connection,
  body: fn(Connection) -> Result(a, SqlError),
) -> Result(a, SqlError) {
  case execute_batch(connection, "SAVEPOINT glust_tx") {
    Error(e) -> Error(e)
    Ok(_) ->
      case body(connection) {
        Ok(value) ->
          case execute_batch(connection, "RELEASE glust_tx") {
            Ok(_) -> Ok(value)
            Error(e) -> {
              let _ = undo(connection)
              Error(e)
            }
          }
        Error(e) -> {
          let _ = undo(connection)
          Error(e)
        }
      }
  }
}

fn undo(connection: Connection) -> Result(Nil, SqlError) {
  execute_batch(connection, "ROLLBACK TO glust_tx; RELEASE glust_tx")
}

fn wrap(result: Result(a, String)) -> Result(a, SqlError) {
  case result {
    Ok(value) -> Ok(value)
    Error(message) -> Error(SqlError(message))
  }
}

/// The version of the SQLite library this program was built with, such as
/// `3.50.2`, asked of a private in-memory database.
pub fn library_version() -> Result(String, SqlError) {
  case open(":memory:") {
    Error(error) -> Error(error)
    Ok(connection) -> {
      let answer = query(connection, "SELECT sqlite_version()", [])
      let _ = close(connection)
      case answer {
        Ok([[Text(version)]]) -> Ok(version)
        Ok(_) -> Error(SqlError("sqlite_version() gave no text"))
        Error(error) -> Error(error)
      }
    }
  }
}
