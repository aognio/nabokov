// SQLite adapter for Nabokov. Deliberately narrow: it runs SQL that the Gleam
// persistence layer writes and returns rows as typed text cells. All schema,
// queries and domain rules live in Gleam.
//
// A value crossing the boundary is a `(kind, text)` pair:
//   "n" null, "i" integer, "r" real, "t" text, "b" blob (hex).

use rusqlite::types::{Value, ValueRef};
use rusqlite::{params_from_iter, Connection};

fn open(path: &str) -> Result<Connection, String> {
    let conn = Connection::open(path).map_err(|e| format!("open {path}: {e}"))?;
    conn.execute_batch(
        "PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000;",
    )
    .map_err(|e| format!("configure {path}: {e}"))?;
    Ok(conn)
}

fn to_value(param: &(String, String)) -> Result<Value, String> {
    let (kind, text) = param;
    match kind.as_str() {
        "n" => Ok(Value::Null),
        "i" => text
            .parse::<i64>()
            .map(Value::Integer)
            .map_err(|e| format!("bad integer parameter {text:?}: {e}")),
        "r" => text
            .parse::<f64>()
            .map(Value::Real)
            .map_err(|e| format!("bad real parameter {text:?}: {e}")),
        "t" => Ok(Value::Text(text.clone())),
        other => Err(format!("unknown parameter kind {other:?}")),
    }
}

fn from_ref(value: ValueRef<'_>) -> (String, String) {
    match value {
        ValueRef::Null => ("n".into(), String::new()),
        ValueRef::Integer(i) => ("i".into(), i.to_string()),
        ValueRef::Real(r) => ("r".into(), r.to_string()),
        ValueRef::Text(t) => ("t".into(), String::from_utf8_lossy(t).into_owned()),
        ValueRef::Blob(b) => ("b".into(), b.iter().map(|x| format!("{x:02x}")).collect()),
    }
}

/// Run one query and return every row.
pub fn query(
    path: String,
    sql: String,
    params: Vec<(String, String)>,
) -> Result<Vec<Vec<(String, String)>>, String> {
    let conn = open(&path)?;
    let values = params.iter().map(to_value).collect::<Result<Vec<_>, _>>()?;
    let mut stmt = conn.prepare(&sql).map_err(|e| format!("prepare: {e}"))?;
    let columns = stmt.column_count();
    let mut rows = stmt
        .query(params_from_iter(values.iter()))
        .map_err(|e| format!("query: {e}"))?;
    let mut out = Vec::new();
    while let Some(row) = rows.next().map_err(|e| format!("query: {e}"))? {
        let mut cells = Vec::with_capacity(columns);
        for i in 0..columns {
            cells.push(from_ref(row.get_ref(i).map_err(|e| format!("read: {e}"))?));
        }
        out.push(cells);
    }
    Ok(out)
}

/// Run statements in one transaction. Each statement carries the number of
/// rows it must change (`-1` for any); a mismatch rolls everything back. This
/// gives the Gleam side optimistic checks such as "the counter was still N".
pub fn execute(
    path: String,
    statements: Vec<(String, Vec<(String, String)>, i64)>,
) -> Result<i64, String> {
    let mut conn = open(&path)?;
    let tx = conn.transaction().map_err(|e| format!("begin: {e}"))?;
    let mut total = 0i64;
    for (index, (sql, params, expected)) in statements.iter().enumerate() {
        let values = params.iter().map(to_value).collect::<Result<Vec<_>, _>>()?;
        let changed = tx
            .execute(sql, params_from_iter(values.iter()))
            .map_err(|e| format!("statement {}: {e}", index + 1))? as i64;
        if *expected >= 0 && changed != *expected {
            return Err(format!(
                "statement {} changed {changed} row(s), expected {expected}; nothing was saved",
                index + 1
            ));
        }
        total += changed;
    }
    tx.commit().map_err(|e| format!("commit: {e}"))?;
    Ok(total)
}

/// Run a script of schema statements (migrations) in one transaction.
pub fn execute_script(path: String, script: String) -> Result<(), String> {
    let mut conn = open(&path)?;
    let tx = conn.transaction().map_err(|e| format!("begin: {e}"))?;
    tx.execute_batch(&script).map_err(|e| format!("migration: {e}"))?;
    tx.commit().map_err(|e| format!("commit: {e}"))
}
