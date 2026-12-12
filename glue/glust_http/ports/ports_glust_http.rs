//! Rust port for `glust_http`: a small blocking HTTP/1.1 server over
//! `std::net`, bound to the loopback address only.
//!
//! One request per connection (`Connection: close`). The request head is at
//! most 16 KiB and the body at most 1 MiB, read by `Content-Length` only;
//! chunked request bodies are refused. Listeners live in a thread-local
//! table and Gleam holds their id.

use crate::glust_http::{Request, Response};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{Ipv4Addr, Shutdown, TcpListener, TcpStream};
use std::time::Duration;

const MAX_HEAD: usize = 16 * 1024;
const MAX_BODY: usize = 1024 * 1024;
const TIMEOUT: Duration = Duration::from_secs(5);

thread_local! {
    static LISTENERS: RefCell<HashMap<i64, TcpListener>> = RefCell::new(HashMap::new());
    static PENDING: RefCell<HashMap<i64, TcpStream>> = RefCell::new(HashMap::new());
    static NEXT_ID: Cell<i64> = const { Cell::new(1) };
}

fn next_id() -> i64 {
    NEXT_ID.with(|next| {
        let id = next.get();
        next.set(id + 1);
        id
    })
}

/// Bind 127.0.0.1 on `port` (0 picks a free port).
pub fn listen(port: i64) -> Result<i64, String> {
    let port = u16::try_from(port).map_err(|_| format!("port {port} is out of range"))?;
    let listener =
        TcpListener::bind((Ipv4Addr::LOCALHOST, port)).map_err(|e| format!("listen on port {port}: {e}"))?;
    let id = next_id();
    LISTENERS.with(|all| all.borrow_mut().insert(id, listener));
    Ok(id)
}

pub fn local_port(id: i64) -> Result<i64, String> {
    with_listener(id, |l| l.local_addr().map(|a| i64::from(a.port())).map_err(|e| e.to_string()))
}

pub fn close(id: i64) -> Result<(), String> {
    LISTENERS
        .with(|all| all.borrow_mut().remove(&id))
        .map(|_| ())
        .ok_or_else(|| format!("listener {id} is already closed"))
}

fn with_listener<T>(id: i64, f: impl FnOnce(&TcpListener) -> Result<T, String>) -> Result<T, String> {
    LISTENERS.with(|all| {
        let all = all.borrow();
        let listener = all
            .get(&id)
            .ok_or_else(|| format!("listener {id} is closed or was opened on another thread"))?;
        f(listener)
    })
}

/// Accept one connection and answer its one request. A request that cannot
/// be read gets a 4xx or 5xx answer without calling the handler, and the
/// error is returned.
pub fn handle_one(id: i64, handler: impl Clone + Fn(Request) -> Response) -> Result<(), String> {
    let (mut stream, _) = with_listener(id, |l| l.accept().map_err(|e| format!("accept: {e}")))?;
    let _ = stream.set_read_timeout(Some(TIMEOUT));
    let _ = stream.set_write_timeout(Some(TIMEOUT));
    let outcome = match read_request(&mut stream) {
        Ok(request) => {
            let response = handler(request);
            match encode_response(&response) {
                Ok(bytes) => write_all(&mut stream, &bytes),
                Err(problem) => {
                    let _ = write_all(&mut stream, &plain(500, "Internal Server Error"));
                    Err(problem)
                }
            }
        }
        Err((status, problem)) => {
            let _ = write_all(&mut stream, &plain(status, reason(status)));
            Err(problem)
        }
    };
    let _ = stream.shutdown(Shutdown::Both);
    outcome
}

/// Answer requests until accepting a connection fails. A request that goes
/// wrong is answered with an error status and does not stop the server.
pub fn serve(id: i64, handler: impl Clone + Fn(Request) -> Response) -> String {
    loop {
        if let Err(problem) = handle_one(id, handler.clone()) {
            if problem.starts_with("accept:") || problem.starts_with("listener ") {
                return problem;
            }
        }
    }
}

fn write_all(stream: &mut TcpStream, bytes: &[u8]) -> Result<(), String> {
    stream.write_all(bytes).and_then(|_| stream.flush()).map_err(|e| format!("write: {e}"))
}

type Refusal = (i64, String);

fn read_request(stream: &mut TcpStream) -> Result<Request, Refusal> {
    let mut buffer: Vec<u8> = Vec::new();
    let mut chunk = [0u8; 4096];
    let head_end = loop {
        if let Some(at) = find(&buffer, b"\r\n\r\n") {
            break at;
        }
        if buffer.len() > MAX_HEAD {
            return Err((431, "request head is larger than 16 KiB".to_string()));
        }
        let n = stream.read(&mut chunk).map_err(|e| (408, format!("read: {e}")))?;
        if n == 0 {
            return Err((400, "connection closed before the request head ended".to_string()));
        }
        buffer.extend_from_slice(&chunk[..n]);
    };
    if head_end > MAX_HEAD {
        return Err((431, "request head is larger than 16 KiB".to_string()));
    }
    let head = std::str::from_utf8(&buffer[..head_end])
        .map_err(|_| (400, "request head is not UTF-8".to_string()))?;
    let mut lines = head.split("\r\n");
    let request_line = lines.next().unwrap_or_default();
    let mut parts = request_line.split(' ');
    let (method, target, version) = match (parts.next(), parts.next(), parts.next(), parts.next()) {
        (Some(m), Some(t), Some(v), None) if !m.is_empty() && t.starts_with('/') => (m, t, v),
        _ => return Err((400, format!("bad request line: {request_line:?}"))),
    };
    if !method.bytes().all(|b| b.is_ascii_uppercase()) {
        return Err((400, format!("bad method: {method:?}")));
    }
    if version != "HTTP/1.1" && version != "HTTP/1.0" {
        return Err((505, format!("unsupported version: {version:?}")));
    }
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p, q),
        None => (target, ""),
    };
    let mut headers: Vec<(String, String)> = Vec::new();
    for line in lines {
        let Some((name, value)) = line.split_once(':') else {
            return Err((400, format!("bad header line: {line:?}")));
        };
        let token = |c: char| c.is_ascii_alphanumeric() || "!#$%&'*+-.^_`|~".contains(c);
        if name.is_empty() || !name.chars().all(token) {
            return Err((400, format!("bad header name: {name:?}")));
        }
        headers.push((name.to_ascii_lowercase(), value.trim_matches([' ', '\t']).to_string()));
    }
    let header = |wanted: &str| headers.iter().find(|(n, _)| n == wanted).map(|(_, v)| v.clone());
    if header("transfer-encoding").is_some() {
        return Err((501, "chunked or other transfer encodings are not supported".to_string()));
    }
    let length = match header("content-length") {
        None => 0,
        Some(text) => text
            .parse::<usize>()
            .map_err(|_| (400, format!("bad content-length: {text:?}")))?,
    };
    if length > MAX_BODY {
        return Err((413, format!("body of {length} bytes is larger than 1 MiB")));
    }
    let mut body = buffer[head_end + 4..].to_vec();
    while body.len() < length {
        let n = stream.read(&mut chunk).map_err(|e| (408, format!("read: {e}")))?;
        if n == 0 {
            return Err((400, "connection closed before the body ended".to_string()));
        }
        body.extend_from_slice(&chunk[..n]);
    }
    body.truncate(length);
    Ok(Request {
        method: method.to_string(),
        path: path.to_string(),
        query: query.to_string(),
        headers,
        body,
    })
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

/// The response's bytes. A header name or value with a line break (which
/// would let text from a request add headers) or a status outside 100..=599
/// is refused.
fn encode_response(response: &Response) -> Result<Vec<u8>, String> {
    if !(100..=599).contains(&response.status) {
        return Err(format!("status {} is not between 100 and 599", response.status));
    }
    let mut out = format!("HTTP/1.1 {} {}\r\n", response.status, reason(response.status));
    for (name, value) in &response.headers {
        if name.is_empty() || [name, value].iter().any(|t| t.contains(['\r', '\n'])) || name.contains(':') {
            return Err(format!("header {name:?} has a line break or a bad name"));
        }
        let lower = name.to_ascii_lowercase();
        if lower == "content-length" || lower == "connection" {
            continue;
        }
        out.push_str(&format!("{name}: {value}\r\n"));
    }
    out.push_str(&format!("content-length: {}\r\nconnection: close\r\n\r\n", response.body.len()));
    let mut bytes = out.into_bytes();
    bytes.extend_from_slice(&response.body);
    Ok(bytes)
}

fn plain(status: i64, text: &str) -> Vec<u8> {
    format!(
        "HTTP/1.1 {status} {}\r\ncontent-type: text/plain; charset=utf-8\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{text}",
        reason(status),
        text.len()
    )
    .into_bytes()
}

fn reason(status: i64) -> &'static str {
    match status {
        200 => "OK",
        201 => "Created",
        204 => "No Content",
        301 => "Moved Permanently",
        303 => "See Other",
        304 => "Not Modified",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        408 => "Request Timeout",
        409 => "Conflict",
        413 => "Content Too Large",
        415 => "Unsupported Media Type",
        431 => "Request Header Fields Too Large",
        500 => "Internal Server Error",
        501 => "Not Implemented",
        505 => "HTTP Version Not Supported",
        _ => "Status",
    }
}

// A raw client, for tests in one thread: `send_raw` connects and writes the
// request before the server accepts (the kernel queues both), then
// `handle_one` answers it, then `receive_raw` reads the whole answer.

pub fn send_raw(port: i64, request: Vec<u8>) -> Result<i64, String> {
    let port = u16::try_from(port).map_err(|_| format!("port {port} is out of range"))?;
    let mut stream = TcpStream::connect((Ipv4Addr::LOCALHOST, port)).map_err(|e| format!("connect: {e}"))?;
    let _ = stream.set_read_timeout(Some(TIMEOUT));
    stream.write_all(&request).map_err(|e| format!("write: {e}"))?;
    let id = next_id();
    PENDING.with(|all| all.borrow_mut().insert(id, stream));
    Ok(id)
}

pub fn receive_raw(id: i64) -> Result<Vec<u8>, String> {
    let mut stream = PENDING
        .with(|all| all.borrow_mut().remove(&id))
        .ok_or_else(|| format!("no request {id} is waiting"))?;
    let mut out = Vec::new();
    stream.read_to_end(&mut out).map_err(|e| format!("read: {e}"))?;
    Ok(out)
}
