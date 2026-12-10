//! Rust port for `glust_fs` and `glust_fs/process`, over the standard
//! library only.

use crate::glust_fs::{FsError, Kind};
use std::io::{BufRead, ErrorKind, Read, Write};

fn error(path: &str, e: std::io::Error) -> FsError {
    let path = path.to_string();
    match e.kind() {
        ErrorKind::NotFound => FsError::NotFound { path },
        ErrorKind::AlreadyExists => FsError::AlreadyExists { path },
        ErrorKind::PermissionDenied => FsError::PermissionDenied { path },
        ErrorKind::InvalidData => FsError::NotText { path },
        _ => FsError::Other {
            path,
            message: e.to_string(),
        },
    }
}

pub fn read_text(path: String) -> Result<String, FsError> {
    std::fs::read_to_string(&path).map_err(|e| error(&path, e))
}

pub fn read_bytes(path: String) -> Result<Vec<u8>, FsError> {
    std::fs::read(&path).map_err(|e| error(&path, e))
}

pub fn write_text(path: String, contents: String) -> Result<(), FsError> {
    std::fs::write(&path, contents).map_err(|e| error(&path, e))
}

pub fn write_bytes(path: String, contents: Vec<u8>) -> Result<(), FsError> {
    std::fs::write(&path, contents).map_err(|e| error(&path, e))
}

pub fn append_text(path: String, contents: String) -> Result<(), FsError> {
    std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)
        .and_then(|mut file| file.write_all(contents.as_bytes()))
        .map_err(|e| error(&path, e))
}

pub fn kind(path: String) -> Kind {
    match std::fs::metadata(&path) {
        Ok(meta) if meta.is_file() => Kind::File,
        Ok(meta) if meta.is_dir() => Kind::Directory,
        Ok(_) => Kind::Special,
        Err(_) => Kind::Missing,
    }
}

pub fn list(path: String) -> Result<Vec<String>, FsError> {
    let mut names = Vec::new();
    for entry in std::fs::read_dir(&path).map_err(|e| error(&path, e))? {
        let entry = entry.map_err(|e| error(&path, e))?;
        match entry.file_name().into_string() {
            Ok(name) => names.push(name),
            Err(_) => return Err(FsError::NotText { path }),
        }
    }
    names.sort();
    Ok(names)
}

pub fn make_dirs(path: String) -> Result<(), FsError> {
    std::fs::create_dir_all(&path).map_err(|e| error(&path, e))
}

pub fn delete_file(path: String) -> Result<(), FsError> {
    std::fs::remove_file(&path).map_err(|e| error(&path, e))
}

pub fn delete_dir_all(path: String) -> Result<(), FsError> {
    std::fs::remove_dir_all(&path).map_err(|e| error(&path, e))
}

pub fn rename(from: String, to: String) -> Result<(), FsError> {
    std::fs::rename(&from, &to).map_err(|e| error(&from, e))
}

pub fn make_temp_dir(prefix: String) -> Result<String, FsError> {
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let base = std::env::temp_dir();
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(0);
    for _ in 0..100 {
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = base.join(format!("{prefix}{}-{nanos}-{n}", std::process::id()));
        let text = path.to_string_lossy().into_owned();
        match std::fs::create_dir(&path) {
            Ok(()) => return Ok(text),
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(error(&text, e)),
        }
    }
    Err(FsError::Other {
        path: base.to_string_lossy().into_owned(),
        message: "could not find a free name for a temporary folder".to_string(),
    })
}

pub fn arguments() -> Vec<String> {
    std::env::args_os()
        .skip(1)
        .map(|a| a.to_string_lossy().into_owned())
        .collect()
}

pub fn get_env(name: String) -> Result<String, ()> {
    std::env::var(&name).map_err(|_| ())
}

pub fn current_dir() -> Result<String, FsError> {
    std::env::current_dir()
        .map(|p| p.to_string_lossy().into_owned())
        .map_err(|e| error(".", e))
}

pub fn read_line() -> Result<String, ()> {
    let mut line = String::new();
    match std::io::stdin().lock().read_line(&mut line) {
        Ok(0) | Err(_) => Err(()),
        Ok(_) => {
            if line.ends_with('\n') {
                line.pop();
                if line.ends_with('\r') {
                    line.pop();
                }
            }
            Ok(line)
        }
    }
}

pub fn read_all_input() -> Result<String, FsError> {
    let mut text = String::new();
    std::io::stdin()
        .read_to_string(&mut text)
        .map(|_| text)
        .map_err(|e| error("<stdin>", e))
}

pub fn exit(code: i64) {
    let _ = std::io::stdout().flush();
    let _ = std::io::stderr().flush();
    std::process::exit(code as i32)
}
