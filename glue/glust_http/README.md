# glust_http

A small blocking HTTP/1.1 server for local tools, over Rust std
(`std::net`): no crate. It listens on 127.0.0.1 only and answers one
request per connection. This is the spike for task G1.1; the web
interface (M3) will decide whether it is enough.

```gleam
let assert Ok(listener) = glust_http.listen(8080)
glust_http.serve(listener, fn(request) {
  case request.path {
    "/" -> glust_http.html(200, "<h1>Hello</h1>")
    _ -> glust_http.text(404, "Not found")
  }
})
```

| Function | What it does |
|---|---|
| `listen(port)` | Listens on 127.0.0.1; port 0 picks a free port. |
| `port(listener)` | The port it is bound to. |
| `handle_one(listener, handler)` | Waits for one connection and answers its request. |
| `serve(listener, handler)` | Answers requests until the listener fails. |
| `close(listener)` | Stops listening. |
| `header(request, name)` | A request header by its lower-case name. |
| `text(status, body)`, `html(status, body)` | Responses with a content type. |
| `send_raw(port, bytes)`, `receive_raw(sent)` | For tests in one thread: write a raw request before `handle_one`, read the raw answer after. |

What it does with requests:

- The path and query are given as sent (`/notes/7`, `tag=sea&x=1`); decoding
  them is up to the program.
- The head is at most 16 KiB (431 otherwise) and the body at most 1 MiB (413),
  read by `content-length`. A chunked body is refused with 501, an unknown
  HTTP version with 505, and anything it cannot read with 400. In each case
  the handler is not called.
- It adds `content-length` and `connection: close` to every response. A
  response header with a line break (which could let request text add
  headers) or a status outside 100 to 599 becomes a 500.
- One request at a time, in the calling thread. Reads and writes time out
  after 5 seconds, so a slow client cannot hold the server for long.

Tests: 8 in `test/`, and `examples/check.sh` starts `examples/hello_server`
and asks it for pages with curl.
