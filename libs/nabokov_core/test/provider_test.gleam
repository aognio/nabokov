//// The provider interface tests (FR-AI-001), run against the mock
//// (FR-AI-002). A real provider (N11.2) is held to the same rules by
//// `provider.call`.

import gleam/list
import nabokov_core/json.{JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/mock.{Fail, Rule, Say}
import nabokov_core/provider.{
  BadReply, Cancelled, Capabilities, Data, Finished, Invalid, Message, PlainText, Request, Structured, System, Text,
  TokenLimit, Tool, ToolCall, ToolCalls, Unauthorized, Usage, User,
}

fn ask(text: String) {
  Request(
    model: "mock-small",
    messages: [Message(System, "You help a novelist."), Message(User, text)],
    output: PlainText,
    tools: [],
    max_tokens: 200,
  )
}

fn never() {
  False
}

/// Ask the mock, scripted with these rules.
fn run(rules, request) {
  provider.call(mock.provider(), fn(r) { mock.complete(rules, r) }, request, never)
}

pub fn text_is_deterministic_and_names_its_model_test() {
  let rules = []
  let assert Ok(a) = run(rules, ask("Summarize the ferry scene."))
  let assert Ok(b) = run(rules, ask("Summarize the ferry scene."))
  let assert True = a == b
  let assert Text("mock reply to: Summarize the ferry scene.") = a.content
  let assert "mock-small" = a.model
  let assert Finished = a.stop
  let assert Ok(c) = run(rules, Request(..ask("x"), model: "mock-large"))
  let assert "mock-large" = c.model
  let assert Error(Invalid(_)) = run(rules, Request(..ask("x"), model: "gpt-x"))
}

pub fn tokens_and_cost_are_counted_test() {
  let rules = [Rule("", Say(Text("A ferry, at dawn, leaves.")))]
  let request = ask("Summarize.")
  let assert Ok(r) = run(rules, request)
  let input = provider.estimate_input(request)
  let assert True = r.usage == Usage(input, 7)
  // One dollar per million in, two per million out: rounded up.
  let assert True = r.cost == { input * 1_000_000 + 7 * 2_000_000 + 999_999 } / 1_000_000
  let assert True = provider.worst_cost(mock.provider(), request) >= r.cost
  let assert 0 = provider.estimate_tokens("")
  let assert 1 = provider.estimate_tokens("abc")
  let assert 2 = provider.estimate_tokens("abcde")
}

pub fn a_reply_stops_at_the_token_limit_test() {
  let long = "The ferry leaves at dawn and nobody waves. "
  let rules = [Rule("", Say(Text(long <> long <> long)))]
  let assert Ok(r) = run(rules, Request(..ask("go"), max_tokens: 5))
  let assert TokenLimit = r.stop
  let assert True = r.usage.output_tokens <= 5
  let assert Error(Invalid(_)) = run(rules, Request(..ask("go"), max_tokens: 0))
}

pub fn structured_output_matches_its_schema_test() {
  let schema =
    JObject([
      #(
        "properties",
        JObject([
          #("title", JObject([#("type", JString("string"))])),
          #("kind", JObject([#("enum", JArray([JString("idea"), JString("scene_draft")]))])),
          #("tags", JObject([#("elements", JObject([#("type", JString("string"))]))])),
          #("year", JObject([#("type", JString("int32")), #("nullable", JBool(True))])),
          #("draft", JObject([#("ref", JString("flag"))])),
        ]),
      ),
      #("definitions", JObject([#("flag", JObject([#("type", JString("boolean"))]))])),
    ])
  let request = Request(..ask("Extract the artifacts."), output: Structured(schema))
  let assert Ok(r) = run([], request)
  let assert Data(JObject([
    #("title", JString("")),
    #("kind", JString("idea")),
    #("tags", JArray([])),
    #("year", JNull),
    #("draft", JBool(False)),
  ])) = r.content
  // A scripted answer is given as it is.
  let given = JObject([#("title", JString("Ferry"))])
  let assert Ok(s) = run([Rule("Extract", Say(Data(given)))], request)
  let assert True = s.content == Data(given)
  // Text where data was asked for breaks the interface.
  let assert Error(BadReply(_)) =
    run([Rule("", Say(Text("no")))], request)
}

pub fn tools_are_optional_and_checked_test() {
  let tool = Tool("search", "Search the project.", JObject([#("properties", JObject([]))]))
  let request = Request(..ask("Find the lamp."), tools: [tool])
  let calls = ToolCalls([ToolCall("search", JObject([#("query", JString("lamp"))]))])
  let assert Ok(r) = run([Rule("lamp", Say(calls))], request)
  let assert True = r.content == calls
  // A call to a tool that was not offered.
  let other = ToolCalls([ToolCall("delete", JObject([]))])
  let assert Error(BadReply(_)) = run([Rule("", Say(other))], request)
  // A provider without tools refuses the request before sending it.
  let plain = mock.limited(Capabilities(structured: False, tools: False, embeddings: False))
  let ask_plain = fn(request) { provider.call(plain, fn(r) { mock.complete([], r) }, request, never) }
  let assert Error(Invalid("mock does not call tools")) = ask_plain(request)
  let assert Error(Invalid("mock does not give structured output")) =
    ask_plain(Request(..ask("x"), output: Structured(JObject([]))))
  let assert Error(Invalid("two tools are named search")) =
    run([], Request(..request, tools: [tool, tool]))
}

pub fn embeddings_are_optional_and_deterministic_test() {
  let p = mock.provider()
  let assert Ok([a, b, c]) = provider.embed(p, mock.embed, "mock-embed", ["ferry", "ferry", "lamp"])
  let assert True = a == b
  let assert False = a == c
  let assert 32 = list.length(a)
  let assert True = list.all(a, fn(x) { x >=. 0.0 && x <=. 1.0 })
  // Texts that share words point the same way; a word under three letters
  // or a text with none counts for nothing.
  let assert Ok([d, e, f]) = provider.embed(p, mock.embed, "mock-embed", ["Ferry, at night!", "ferry night", "a b"])
  let assert True = d == e
  let assert True = list.all(f, fn(x) { x == 0.0 })
  let assert Ok([]) = provider.embed(p, mock.embed, "mock-embed", [])
  let assert Error(Invalid(_)) = provider.embed(p, mock.embed, "mock-small", ["x"])
  let none = mock.limited(Capabilities(structured: True, tools: True, embeddings: False))
  let assert Error(Invalid("mock does not make embeddings")) = provider.embed(none, mock.embed, "mock-embed", ["x"])
}

pub fn a_cancelled_request_gives_no_reply_test() {
  let assert Error(Cancelled) =
    provider.call(mock.provider(), fn(r) { mock.complete([], r) }, ask("x"), fn() { True })
}

pub fn failures_come_through_test() {
  let rules = [Rule("secret", Fail(Unauthorized("the key was refused")))]
  let assert Error(Unauthorized(m)) = run(rules, ask("a secret plan"))
  let assert "not authorized: the key was refused" = provider.failure_text(Unauthorized(m))
  let assert Ok(_) = run(rules, ask("an open plan"))
  let assert Error(Invalid("a request needs at least one message")) =
    run(rules, Request(..ask("x"), messages: []))
  let assert JInt(0) = mock.example(JObject([#("type", JString("uint8"))]))
}

pub fn rules_can_be_written_as_json_test() {
  let assert Ok(rules) =
    mock.rules_from_json(
      JArray([
        JObject([#("when", JString("busy")), #("fail", JString("rate_limited")), #("message", JString("slow down"))]),
        JObject([#("when", JString("ideas")), #("data", JObject([#("n", JInt(2))]))]),
        JObject([#("text", JString("anything else"))]),
      ]),
    )
  let assert Error(provider.RateLimited("slow down")) = mock.complete(rules, ask("are you busy?"))
  let assert Ok(reply) = mock.complete(rules, ask("the ideas please"))
  let assert Data(JObject([#("n", JInt(2))])) = reply.content
  let assert Ok(other) = mock.complete(rules, ask("hello"))
  let assert Text("anything else") = other.content
  let assert Error("mock rule 1: give exactly one of text, data or fail") =
    mock.rules_from_json(JArray([JObject([#("text", JString("a")), #("fail", JString("refused"))])]))
  let assert Error("mock rule 1: no failure late") =
    mock.rules_from_json(JArray([JObject([#("fail", JString("late"))])]))
  let assert Error("mock rules are a JSON list of objects") = mock.rules_from_json(JObject([]))
}
