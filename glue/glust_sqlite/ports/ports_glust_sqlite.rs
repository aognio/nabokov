//! Rust port for `glust_sqlite`, over rusqlite.
//!
//! Gleam types cannot hold Rust values, so open connections live in a
//! thread-local table and Gleam holds their id. A connection is only usable
//! on the thread that opened it.

use crate::glust_sqlite::Value;
use rusqlite::types::{Value as SqlValue, ValueRef};
use rusqlite::{params_from_iter, Connection, OpenFlags};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;

thread_local! {
    static CONNECTIONS: RefCell<HashMap<i64, Connection>> = RefCell::new(HashMap::new());
    static NEXT_ID: Cell<i64> = const { Cell::new(1) };
}

fn with_connection<T>(
    id: i64,
    f: impl FnOnce(&Connection) -> rusqlite::Result<T>,
) -> Result<T, String> {
    CONNECTIONS.with(|conns| {
        let conns = conns.borrow();
        let conn = conns
            .get(&id)
            .ok_or_else(|| format!("connection {id} is closed or was opened on another thread"))?;
        f(conn).map_err(|e| e.to_string())
    })
}

pub fn open(path: String) -> Result<i64, String> {
    let conn = Connection::open(&path).map_err(|e| format!("open {path}: {e}"))?;
    if path != ":memory:" {
        conn.pragma_update(None, "journal_mode", "WAL")
            .map_err(|e| e.to_string())?;
    }
    conn.pragma_update(None, "foreign_keys", "ON")
        .map_err(|e| e.to_string())?;
    Ok(register(conn))
}

/// Open an existing file without writing to it: no file is created, no
/// pragma that writes is set (so a rollback-journal file keeps its journal
/// mode and gets no `-wal` or `-shm` files), and statements that write fail.
pub fn open_read_only(path: String) -> Result<i64, String> {
    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let conn = Connection::open_with_flags(&path, flags).map_err(|e| format!("open {path}: {e}"))?;
    Ok(register(conn))
}

fn register(conn: Connection) -> i64 {
    let id = NEXT_ID.with(|next| {
        let id = next.get();
        next.set(id + 1);
        id
    });
    CONNECTIONS.with(|conns| conns.borrow_mut().insert(id, conn));
    id
}

pub fn close(id: i64) -> Result<(), String> {
    let conn = CONNECTIONS
        .with(|conns| conns.borrow_mut().remove(&id))
        .ok_or_else(|| format!("connection {id} is already closed"))?;
    conn.close().map_err(|(_, e)| e.to_string())
}

fn to_sql(value: Value) -> SqlValue {
    match value {
        Value::Null => SqlValue::Null,
        Value::Int(i) => SqlValue::Integer(i),
        Value::Float(f) => SqlValue::Real(f),
        Value::Text(s) => SqlValue::Text(s),
        Value::Blob(b) => SqlValue::Blob(b),
    }
}

fn from_sql(value: ValueRef<'_>) -> Value {
    match value {
        ValueRef::Null => Value::Null,
        ValueRef::Integer(i) => Value::Int(i),
        ValueRef::Real(f) => Value::Float(f),
        ValueRef::Text(t) => Value::Text(String::from_utf8_lossy(t).into_owned()),
        ValueRef::Blob(b) => Value::Blob(b.to_vec()),
    }
}

pub fn execute(id: i64, sql: String, params: Vec<Value>) -> Result<i64, String> {
    let params: Vec<SqlValue> = params.into_iter().map(to_sql).collect();
    with_connection(id, |conn| conn.execute(&sql, params_from_iter(params.iter())))
        .map(|changed| changed as i64)
}

pub fn execute_batch(id: i64, sql: String) -> Result<(), String> {
    with_connection(id, |conn| conn.execute_batch(&sql))
}

pub fn query(id: i64, sql: String, params: Vec<Value>) -> Result<Vec<Vec<Value>>, String> {
    let params: Vec<SqlValue> = params.into_iter().map(to_sql).collect();
    with_connection(id, |conn| {
        let mut statement = conn.prepare(&sql)?;
        let columns = statement.column_count();
        let mut rows = statement.query(params_from_iter(params.iter()))?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            let mut values = Vec::with_capacity(columns);
            for i in 0..columns {
                values.push(from_sql(row.get_ref(i)?));
            }
            out.push(values);
        }
        Ok(out)
    })
}
