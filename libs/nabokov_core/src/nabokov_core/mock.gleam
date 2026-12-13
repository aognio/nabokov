//// The deterministic mock provider (spec §30, §35.5; FR-AI-002).
////
//// The same request always gets the same reply, with no network and no
//// key, so the agentic tests run offline. Call it as
//// `provider.call(mock.provider(), fn(r) { mock.complete(rules, r) }, request, cancelled)`.
//// A test scripts the mock with
//// rules: the first rule whose `when` text appears in the last user
//// message decides the answer, which can be a reply or a failure. With no
//// rule, plain text gets a short echo and structured output gets the
//// plainest value its JTD schema allows. Tokens are counted with
//// `provider.estimate_tokens`, and the price is fixed, so the cost of a
//// reply is known in advance.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/json.{type Json, JArray, JBool, JFloat, JInt, JNull, JObject, JString}
import nabokov_core/provider.{
  type Content, type Failure, type Provider, type Reply, type Request, Capabilities, Data, Finished, Price, Provider,
  Reply, Structured, Text, TokenLimit, ToolCalls, Usage, User,
}
import nabokov_core/text

pub const id = "mock"

/// The only embedding model, with vectors of `dimensions` numbers.
pub const embedding_model = "mock-embed"

pub const dimensions = 32

/// One dollar per million input tokens, two per million output tokens.
pub const price = Price(input_per_million: 1_000_000, output_per_million: 2_000_000)

pub type Answer {
  Say(Content)
  Fail(Failure)
}

pub type Rule {
  /// An empty `when` matches every request.
  Rule(when: String, answer: Answer)
}

/// The mock, with two models (`mock-small` and `mock-large`) and every
/// capability.
pub fn provider() -> Provider {
  Provider(
    id: id,
    models: [#("mock-small", price), #("mock-large", price)],
    embedding_models: [embedding_model],
    capabilities: Capabilities(structured: True, tools: True, embeddings: True),
  )
}

/// The mock with only some capabilities, to test what callers do when a
/// provider lacks one.
pub fn limited(capabilities: provider.Capabilities) -> Provider {
  Provider(..provider(), capabilities: capabilities)
}

/// The mock's answer to a request, decided by the rules.
pub fn complete(rules: List(Rule), request: Request) -> Result(Reply, Failure) {
  let asked = last_user_text(request.messages)
  let answer = case list.find(rules, fn(r) { string.contains(asked, r.when) }) {
    Ok(rule) -> rule.answer
    Error(Nil) -> Say(default_content(request, asked))
  }
  case answer {
    Fail(f) -> Error(f)
    Say(content) -> fit(request, content)
  }
}

fn default_content(request: Request, asked: String) -> Content {
  case request.output {
    Structured(schema) -> Data(example(schema))
    _ -> Text("mock reply to: " <> text.truncate(text.squash_whitespace(asked), 80))
  }
}

/// Cut a reply to the request's token limit, as a real model stops.
fn fit(request: Request, content: Content) -> Result(Reply, Failure) {
  let input = provider.estimate_input(request)
  let reply = fn(c, out, stop) { Ok(Reply(request.model, c, Usage(input, out), 0, stop)) }
  let size = provider.estimate_tokens(content_text(content))
  case size <= request.max_tokens, content {
    True, _ -> reply(content, size, Finished)
    False, Text(t) -> {
      let cut = string.slice(t, 0, request.max_tokens * 4)
      reply(Text(cut), int.min(provider.estimate_tokens(cut), request.max_tokens), TokenLimit)
    }
    False, _ -> Error(provider.BadReply("the reply did not fit in " <> int.to_string(request.max_tokens) <> " tokens"))
  }
}

fn content_text(content: Content) -> String {
  case content {
    Text(t) -> t
    Data(d) -> json.to_string(d)
    ToolCalls(calls) ->
      string.join(list.map(calls, fn(c) { c.name <> json.to_string(c.input) }), "")
  }
}

fn last_user_text(messages: List(provider.Message)) -> String {
  list.fold(messages, "", fn(acc, m) {
    case m.role {
      User -> m.text
      _ -> acc
    }
  })
}

/// The plainest value a JTD schema accepts: empty strings and lists, zero,
/// false, the first enum value, every required property, and null where
/// the schema allows it. A `ref` to a definition is followed.
pub fn example(schema: Json) -> Json {
  example_in(schema, definitions(schema), 0)
}

fn definitions(schema: Json) -> List(#(String, Json)) {
  case field(schema, "definitions") {
    Ok(JObject(defs)) -> defs
    _ -> []
  }
}

fn example_in(schema: Json, defs: List(#(String, Json)), depth: Int) -> Json {
  case field(schema, "nullable"), depth > 32 {
    Ok(JBool(True)), _ -> JNull
    _, True -> JNull
    _, False ->
      case field(schema, "type"), field(schema, "enum"), field(schema, "elements"), field(schema, "ref") {
        Ok(JString(t)), _, _, _ -> example_type(t)
        _, Ok(JArray([first, ..])), _, _ -> first
        _, _, Ok(_), _ -> JArray([])
        _, _, _, Ok(JString(name)) ->
          case list.key_find(defs, name) {
            Ok(def) -> example_in(def, defs, depth + 1)
            Error(Nil) -> JNull
          }
        _, _, _, _ ->
          case field(schema, "properties"), field(schema, "discriminator"), field(schema, "mapping") {
            Ok(JObject(props)), _, _ ->
              JObject(list.map(props, fn(p) { #(p.0, example_in(p.1, defs, depth + 1)) }))
            _, Ok(JString(tag)), Ok(JObject([#(value, variant), ..])) ->
              case example_in(variant, defs, depth + 1) {
                JObject(fields) -> JObject([#(tag, JString(value)), ..fields])
                _ -> JObject([#(tag, JString(value))])
              }
            _, _, _ ->
              case field(schema, "optionalProperties"), field(schema, "values") {
                Ok(_), _ -> JObject([])
                _, Ok(_) -> JObject([])
                _, _ -> JNull
              }
          }
      }
  }
}

fn example_type(t: String) -> Json {
  case t {
    "boolean" -> JBool(False)
    "string" -> JString("")
    "timestamp" -> JString("1970-01-01T00:00:00Z")
    "float32" | "float64" -> JFloat(0.0)
    _ -> JInt(0)
  }
}

fn field(schema: Json, name: String) -> Result(Json, Nil) {
  case schema {
    JObject(fields) -> list.key_find(fields, name)
    _ -> Error(Nil)
  }
}

/// A fixed vector for each text: each word of three letters or more is
/// counted in one of `dimensions` slots, chosen by a hash of the word, and
/// the counts are divided by the number of words. So texts that share
/// words point the same way, which is enough to test search by meaning
/// offline; it is not meaning. A text with no such word gets zeros.
pub fn embed(model: String, texts: List(String)) -> Result(List(List(Float)), Failure) {
  case model == embedding_model {
    False -> Error(provider.Invalid("the mock embeds only with " <> embedding_model))
    True -> Ok(list.map(texts, vector))
  }
}

fn vector(t: String) -> List(Float) {
  let slots =
    words(string.lowercase(t))
    |> list.filter(fn(w) { string.length(w) >= 3 })
    |> list.map(slot)
  let total = int.to_float(int.max(1, list.length(slots)))
  list.map(list.range(0, dimensions - 1), fn(d) {
    int.to_float(list.count(slots, fn(s) { s == d })) /. total
  })
}

fn words(t: String) -> List(String) {
  let #(done, current) =
    list.fold(string.to_graphemes(t), #([], ""), fn(acc, g) {
      case is_word_char(g) {
        True -> #(acc.0, acc.1 <> g)
        False ->
          case acc.1 {
            "" -> acc
            w -> #([w, ..acc.0], "")
          }
      }
    })
  let all = case current {
    "" -> done
    w -> [w, ..done]
  }
  list.reverse(all)
}

fn is_word_char(g: String) -> Bool {
  string.lowercase(g) != string.uppercase(g) || string.contains("0123456789", g) && g != ""
}

fn slot(word: String) -> Int {
  string.to_utf_codepoints(word)
  |> list.fold(7, fn(h, cp) { { h * 31 + string.utf_codepoint_to_int(cp) } % 1_000_003 })
  |> fn(h) { h % dimensions }
}

/// Rules written as JSON, so a script can drive the mock without code:
/// a list of objects, each with `when` (text to look for in the last user
/// message; "" or absent matches every request) and one of `text` (a plain
/// reply), `data` (a structured reply) or `fail` (one of invalid,
/// unauthorized, rate_limited, refused, unavailable, bad_reply, cancelled,
/// with an optional `message`).
pub fn rules_from_json(value: Json) -> Result(List(Rule), String) {
  case value {
    JArray(items) ->
      list.index_map(items, fn(item, i) { #(item, i + 1) })
      |> list.try_map(fn(pair) {
        case rule_from_json(pair.0) {
          Ok(rule) -> Ok(rule)
          Error(why) -> Error("mock rule " <> int.to_string(pair.1) <> ": " <> why)
        }
      })
    _ -> Error("mock rules are a JSON list of objects")
  }
}

fn rule_from_json(item: Json) -> Result(Rule, String) {
  case item {
    JObject(fields) -> {
      let when = case list.key_find(fields, "when") {
        Ok(JString(w)) -> Ok(w)
        Error(Nil) -> Ok("")
        Ok(_) -> Error("`when` is text")
      }
      let message = case list.key_find(fields, "message") {
        Ok(JString(m)) -> m
        _ -> "scripted failure"
      }
      let answer = case
        list.key_find(fields, "text"),
        list.key_find(fields, "data"),
        list.key_find(fields, "fail")
      {
        Ok(JString(t)), Error(Nil), Error(Nil) -> Ok(Say(Text(t)))
        Error(Nil), Ok(d), Error(Nil) -> Ok(Say(Data(d)))
        Error(Nil), Error(Nil), Ok(JString(code)) -> failure_of(code, message) |> result_map(Fail)
        Ok(_), Error(Nil), Error(Nil) -> Error("`text` is text")
        _, _, _ -> Error("give exactly one of text, data or fail")
      }
      case when, answer {
        Ok(w), Ok(a) -> Ok(Rule(w, a))
        Error(e), _ -> Error(e)
        _, Error(e) -> Error(e)
      }
    }
    _ -> Error("a rule is an object")
  }
}

fn result_map(r: Result(a, String), f: fn(a) -> b) -> Result(b, String) {
  case r {
    Ok(v) -> Ok(f(v))
    Error(e) -> Error(e)
  }
}

fn failure_of(code: String, message: String) -> Result(Failure, String) {
  case code {
    "invalid" -> Ok(provider.Invalid(message))
    "unauthorized" -> Ok(provider.Unauthorized(message))
    "rate_limited" -> Ok(provider.RateLimited(message))
    "refused" -> Ok(provider.Refused(message))
    "unavailable" -> Ok(provider.Unavailable(message))
    "bad_reply" -> Ok(provider.BadReply(message))
    "cancelled" -> Ok(provider.Cancelled)
    _ -> Error("no failure " <> code)
  }
}
