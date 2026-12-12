//// A small blocking HTTP/1.1 server for local tools. It listens on
//// 127.0.0.1 only, answers one request per connection, and calls your
//// handler for each request.
////
//// Limits: the request head is at most 16 KiB and the body at most 1 MiB,
//// read by `content-length`; chunked request bodies are refused with 501.
//// The path and query are given as sent: decoding them is up to you.

pub opaque type Listener {
  Listener(id: Int)
}

/// A request. Header names are lower case.
pub type Request {
  Request(
    method: String,
    path: String,
    query: String,
    headers: List(#(String, String)),
    body: BitArray,
  )
}

/// A response. `content-length` and `connection: close` are added for you.
pub type Response {
  Response(status: Int, headers: List(#(String, String)), body: BitArray)
}

pub type HttpError {
  HttpError(message: String)
}

@external(erlang, "ports_glust_http", "listen")
fn port_listen(port: Int) -> Result(Int, String)

@external(erlang, "ports_glust_http", "local_port")
fn port_local_port(id: Int) -> Result(Int, String)

@external(erlang, "ports_glust_http", "close")
fn port_close(id: Int) -> Result(Nil, String)

@external(erlang, "ports_glust_http", "handle_one")
fn port_handle_one(id: Int, handler: fn(Request) -> Response) -> Result(Nil, String)

@external(erlang, "ports_glust_http", "serve")
fn port_serve(id: Int, handler: fn(Request) -> Response) -> String

@external(erlang, "ports_glust_http", "send_raw")
fn port_send_raw(port: Int, request: BitArray) -> Result(Int, String)

@external(erlang, "ports_glust_http", "receive_raw")
fn port_receive_raw(id: Int) -> Result(BitArray, String)

/// Listen on 127.0.0.1. Port 0 picks a free port; see `port`.
pub fn listen(port: Int) -> Result(Listener, HttpError) {
  case port_listen(port) {
    Ok(id) -> Ok(Listener(id))
    Error(message) -> Error(HttpError(message))
  }
}

/// The port the listener is bound to.
pub fn port(listener: Listener) -> Result(Int, HttpError) {
  wrap(port_local_port(listener.id))
}

/// Stop listening.
pub fn close(listener: Listener) -> Result(Nil, HttpError) {
  wrap(port_close(listener.id))
}

/// Wait for one connection and answer its request with `handler`. A request
/// that cannot be read is answered with an error status (400, 413, 431,
/// 501 or 505) without calling `handler`, and returned as an error.
pub fn handle_one(
  listener: Listener,
  handler: fn(Request) -> Response,
) -> Result(Nil, HttpError) {
  wrap(port_handle_one(listener.id, handler))
}

/// Answer requests until the listener fails. Returns only then.
pub fn serve(listener: Listener, handler: fn(Request) -> Response) -> HttpError {
  HttpError(port_serve(listener.id, handler))
}

/// The value of a request header, by its lower-case name.
pub fn header(request: Request, name: String) -> Result(String, Nil) {
  find(request.headers, name)
}

fn find(headers: List(#(String, String)), name: String) -> Result(String, Nil) {
  case headers {
    [] -> Error(Nil)
    [#(n, value), ..] if n == name -> Ok(value)
    [_, ..rest] -> find(rest, name)
  }
}

/// A plain text response.
pub fn text(status: Int, body: String) -> Response {
  Response(status, [#("content-type", "text/plain; charset=utf-8")], <<body:utf8>>)
}

/// An HTML response.
pub fn html(status: Int, body: String) -> Response {
  Response(status, [#("content-type", "text/html; charset=utf-8")], <<body:utf8>>)
}

/// For tests in one thread: connect to `port` on 127.0.0.1 and write the raw
/// request now; read the answer with `receive_raw` after `handle_one`.
pub fn send_raw(port: Int, request: BitArray) -> Result(Int, HttpError) {
  wrap(port_send_raw(port, request))
}

/// For tests: the raw answer to a request sent with `send_raw`.
pub fn receive_raw(sent: Int) -> Result(BitArray, HttpError) {
  wrap(port_receive_raw(sent))
}

fn wrap(result: Result(a, String)) -> Result(a, HttpError) {
  case result {
    Ok(value) -> Ok(value)
    Error(message) -> Error(HttpError(message))
  }
}
