import gleam/bit_array
import gleam/string
import glust_http.{type Request, Response}

fn exchange(request: String, handler: fn(Request) -> glust_http.Response) -> #(Result(Nil, glust_http.HttpError), String) {
  let assert Ok(listener) = glust_http.listen(0)
  let assert Ok(port) = glust_http.port(listener)
  let assert Ok(sent) = glust_http.send_raw(port, <<request:utf8>>)
  let handled = glust_http.handle_one(listener, handler)
  let assert Ok(answer) = glust_http.receive_raw(sent)
  let assert Ok(Nil) = glust_http.close(listener)
  let assert Ok(text) = bit_array.to_string(answer)
  #(handled, text)
}

fn echo_handler(request: Request) -> glust_http.Response {
  let agent = case glust_http.header(request, "user-agent") {
    Ok(value) -> value
    Error(Nil) -> "none"
  }
  let assert Ok(body) = bit_array.to_string(request.body)
  glust_http.text(
    200,
    string.join([request.method, request.path, request.query, agent, body], "|"),
  )
}

pub fn get_with_query_and_headers_test() {
  let #(handled, answer) =
    exchange("GET /notes/7?tag=sea&x=1 HTTP/1.1\r\nHost: x\r\nUser-Agent:  probe/1 \r\n\r\n", echo_handler)
  let assert Ok(Nil) = handled
  let assert "HTTP/1.1 200 OK\r\ncontent-type: text/plain; charset=utf-8\r\ncontent-length: 33\r\nconnection: close\r\n\r\nGET|/notes/7|tag=sea&x=1|probe/1|" =
    answer
}

pub fn post_body_by_content_length_test() {
  let #(_, answer) =
    exchange("POST /add HTTP/1.1\r\nContent-Length: 11\r\n\r\nhello world", echo_handler)
  let assert True = string.ends_with(answer, "\r\n\r\nPOST|/add||none|hello world")
}

pub fn bad_request_line_gets_400_without_the_handler_test() {
  let #(handled, answer) =
    exchange("NONSENSE\r\n\r\n", fn(_) { panic as "the handler must not run" })
  let assert Error(glust_http.HttpError(_)) = handled
  let assert True = string.starts_with(answer, "HTTP/1.1 400 Bad Request\r\n")
}

pub fn too_large_body_gets_413_test() {
  let #(handled, answer) =
    exchange("POST /x HTTP/1.1\r\nContent-Length: 2000000\r\n\r\n", echo_handler)
  let assert Error(glust_http.HttpError(_)) = handled
  let assert True = string.starts_with(answer, "HTTP/1.1 413 Content Too Large\r\n")
}

pub fn chunked_body_gets_501_test() {
  let #(_, answer) =
    exchange("POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", echo_handler)
  let assert True = string.starts_with(answer, "HTTP/1.1 501 Not Implemented\r\n")
}

pub fn header_with_a_line_break_gets_500_test() {
  let #(handled, answer) =
    exchange("GET / HTTP/1.1\r\n\r\n", fn(_) {
      Response(200, [#("x-note", "a\r\nset-cookie: evil=1")], <<>>)
    })
  let assert Error(glust_http.HttpError(_)) = handled
  let assert True = string.starts_with(answer, "HTTP/1.1 500 Internal Server Error\r\n")
  let assert False = string.contains(answer, "evil")
}

pub fn html_page_test() {
  let #(_, answer) =
    exchange("GET / HTTP/1.0\r\n\r\n", fn(_) { glust_http.html(200, "<h1>Nabokov</h1>") })
  let assert True =
    string.ends_with(answer, "content-type: text/html; charset=utf-8\r\ncontent-length: 16\r\nconnection: close\r\n\r\n<h1>Nabokov</h1>")
}

pub fn closed_listener_is_an_error_test() {
  let assert Ok(listener) = glust_http.listen(0)
  let assert Ok(Nil) = glust_http.close(listener)
  let assert Error(glust_http.HttpError(_)) = glust_http.port(listener)
  let assert Error(glust_http.HttpError(_)) = glust_http.close(listener)
}

pub fn statuses_used_by_forms_have_their_names_test() {
  let #(_, conflict) = exchange("GET / HTTP/1.1\r\n\r\n", fn(_) { glust_http.text(409, "stale") })
  let assert True = string.starts_with(conflict, "HTTP/1.1 409 Conflict\r\n")
  let #(_, media) = exchange("GET / HTTP/1.1\r\n\r\n", fn(_) { glust_http.text(415, "form") })
  let assert True = string.starts_with(media, "HTTP/1.1 415 Unsupported Media Type\r\n")
}
