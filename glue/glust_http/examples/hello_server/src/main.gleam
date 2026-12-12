//// Serves a page on 127.0.0.1 for the number of requests given as the first
//// argument, then exits. Prints "listening on PORT" first. Used by
//// examples/check.sh.

import gleam/int
import gleam/io
import gleam/string
import glust_fs/process
import glust_http.{type Request, type Response}

pub fn main() {
  let count = case process.arguments() {
    [n, ..] -> result_or(int.parse(n), 1)
    [] -> 1
  }
  let assert Ok(listener) = glust_http.listen(0)
  let assert Ok(port) = glust_http.port(listener)
  io.println("listening on " <> int.to_string(port))
  serve_times(listener, count)
}

fn serve_times(listener: glust_http.Listener, count: Int) -> Nil {
  case count {
    0 -> Nil
    _ -> {
      case glust_http.handle_one(listener, route) {
        Ok(Nil) -> Nil
        Error(glust_http.HttpError(message)) -> io.println_error("refused: " <> message)
      }
      serve_times(listener, count - 1)
    }
  }
}

fn route(request: Request) -> Response {
  case request.method, string.split(request.path, "/") {
    "GET", ["", ""] -> glust_http.html(200, "<h1>Nabokov</h1><p>A page served by Glust.</p>")
    "GET", ["", "hello", name] -> glust_http.text(200, "Hello, " <> name <> "!")
    "GET", _ -> glust_http.text(404, "No page at " <> request.path)
    _, _ -> glust_http.text(405, "Only GET here")
  }
}

fn result_or(result: Result(a, b), default: a) -> a {
  case result {
    Ok(value) -> value
    Error(_) -> default
  }
}
