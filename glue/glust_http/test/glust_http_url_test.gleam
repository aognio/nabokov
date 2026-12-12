import glust_http/url

pub fn encode_test() {
  let assert "Sea%20%26%20Sky%2F%C3%B1%20%F0%9F%99%82-._~" = url.encode("Sea & Sky/ñ 🙂-._~")
  let assert "" = url.encode("")
  let assert "%0A" = url.encode("\n")
}

pub fn decode_test() {
  let assert Ok("Sea & Sky/ñ") = url.decode("Sea%20%26%20Sky%2F%C3%B1")
  let assert Ok("a+b") = url.decode("a+b")
  let assert Ok("ñ") = url.decode("%c3%b1")
  let assert Error(Nil) = url.decode("%ZZ")
  let assert Error(Nil) = url.decode("50%")
  let assert Error(Nil) = url.decode("%4")
  let assert Error(Nil) = url.decode("%FF")
}

pub fn round_trip_test() {
  let text = "Vera's \"book\" <1> & 2 % 🙂"
  let assert Ok(back) = url.decode(url.encode(text))
  let assert True = back == text
}

pub fn path_segments_test() {
  let assert Ok(["projects", "My Book", "artifacts"]) =
    url.path_segments("/projects/My%20Book//artifacts/")
  let assert Ok([]) = url.path_segments("/")
  let assert Error(Nil) = url.path_segments("/a/%G1")
}

pub fn parse_query_test() {
  let assert Ok([#("tag", "sea"), #("name", "Vera N"), #("flag", ""), #("q", "a=b")]) =
    url.parse_query("tag=sea&name=Vera+N&flag&&q=a%3Db")
  let assert Ok([]) = url.parse_query("")
  let assert Error(Nil) = url.parse_query("a=%")
}

pub fn query_to_string_test() {
  let assert "q=a%20b%26c&tag=sea" = url.query_to_string([#("q", "a b&c"), #("tag", "sea")])
}

pub fn escape_html_test() {
  let assert "&lt;b&gt;Tom &amp; &quot;Jo&quot; &#39;x&#39;&lt;/b&gt;" =
    url.escape_html("<b>Tom & \"Jo\" 'x'</b>")
}
