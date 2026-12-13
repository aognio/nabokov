//// The AI provider interface (spec §30; FR-AI-001).
////
//// Nabokov does not depend on one AI provider. A provider is described by
//// plain data (its id, models, prices and capabilities) and reached
//// through two functions the caller passes in: one that completes a
//// request (text, structured output or tool calls) and one that embeds
//// texts. Everything that calls a model goes through `call`, which checks
//// the request against what the provider can do first and the reply after,
//// so every provider is held to the same rules: the model id, token and
//// cost accounting, structured output, tools, and cancel.
////
//// The functions are passed in, not kept in the `Provider` record, because
//// Glust cannot yet keep a capturing closure in a record (Glust task
//// G0.80, waiting on a design decision).
////
//// This module does no I/O. A real provider (N11.2) lives in the app,
//// where it can reach the network; the deterministic mock (`mock.gleam`)
//// lives beside this module so the agentic tests run offline (FR-AI-002).
//// Costs are whole micro-dollars (millionths of a US dollar), so no
//// rounding differs between targets.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/json.{type Json}

/// Who wrote a message in the conversation sent to the model.
pub type Role {
  System
  User
  Assistant
  /// The result of a tool call, sent back to the model.
  ToolResult(name: String)
}

pub type Message {
  Message(role: Role, text: String)
}

/// What the caller wants back.
pub type Output {
  PlainText
  /// A JSON value that matches this JTD schema (RFC 8927).
  Structured(schema: Json)
}

/// A tool the model may ask to call, with its JTD input schema.
pub type Tool {
  Tool(name: String, description: String, input_schema: Json)
}

pub type Request {
  Request(
    model: String,
    messages: List(Message),
    output: Output,
    tools: List(Tool),
    /// The most output tokens the reply may use.
    max_tokens: Int,
  )
}

pub type ToolCall {
  ToolCall(name: String, input: Json)
}

pub type Content {
  Text(String)
  Data(Json)
  ToolCalls(List(ToolCall))
}

/// Why the model stopped.
pub type Stop {
  Finished
  /// The reply reached `max_tokens` and was cut short.
  TokenLimit
}

pub type Usage {
  Usage(input_tokens: Int, output_tokens: Int)
}

/// Prices in micro-dollars for one million tokens.
pub type Price {
  Price(input_per_million: Int, output_per_million: Int)
}

pub type Reply {
  Reply(model: String, content: Content, usage: Usage, cost: Int, stop: Stop)
}

pub type Failure {
  /// The request is not one this provider can serve; nothing was sent.
  Invalid(String)
  /// The key is missing or refused. The message never holds the key.
  Unauthorized(String)
  RateLimited(String)
  /// The model or the service declined the request.
  Refused(String)
  /// The service could not be reached or failed.
  Unavailable(String)
  /// The reply broke the interface: wrong model, too many tokens, missing
  /// data, an unknown tool.
  BadReply(String)
  /// The caller cancelled before the reply was used.
  Cancelled
}

pub type Capabilities {
  Capabilities(structured: Bool, tools: Bool, embeddings: Bool)
}

pub type Provider {
  Provider(
    /// Such as `mock` or `anthropic`; the same id policies name.
    id: String,
    /// Each model the provider serves, with its price.
    models: List(#(String, Price)),
    /// The models `embed` takes; empty when it makes no embeddings.
    embedding_models: List(String),
    capabilities: Capabilities,
  )
}

/// The function that sends a request to the model and reads its reply.
/// The reply's `cost` is ignored: `call` works it out from the price.
pub type Complete =
  fn(Request) -> Result(Reply, Failure)

pub fn model_ids(provider: Provider) -> List(String) {
  list.map(provider.models, fn(m) { m.0 })
}

/// The price of one of the provider's models; zero for any other.
pub fn price(provider: Provider, model: String) -> Price {
  case list.key_find(provider.models, model) {
    Ok(p) -> p
    Error(Nil) -> Price(0, 0)
  }
}

/// The most tokens one request may ask for.
pub const max_output_tokens = 100_000

/// A rough token count: one token for every four bytes, at least one for
/// any text. Providers report exact counts; this is for budgets before a
/// call and for the mock.
pub fn estimate_tokens(text: String) -> Int {
  case string.byte_size(text) {
    0 -> 0
    n -> { n + 3 } / 4
  }
}

/// The tokens a request's messages and tools will use, roughly.
pub fn estimate_input(request: Request) -> Int {
  let messages = list.fold(request.messages, 0, fn(acc, m) { acc + estimate_tokens(m.text) })
  let tools =
    list.fold(request.tools, 0, fn(acc, t) {
      acc + estimate_tokens(t.name <> " " <> t.description <> " " <> json.to_string(t.input_schema))
    })
  let schema = case request.output {
    PlainText -> 0
    Structured(s) -> estimate_tokens(json.to_string(s))
  }
  messages + tools + schema
}

/// The cost of some usage at a price, in micro-dollars, rounded up.
pub fn cost(price: Price, usage: Usage) -> Int {
  let total = usage.input_tokens * price.input_per_million + usage.output_tokens * price.output_per_million
  { total + 999_999 } / 1_000_000
}

/// The most a request could cost: its estimated input and all of its
/// output tokens. A run's budget is checked against this before the call.
pub fn worst_cost(provider: Provider, request: Request) -> Int {
  cost(price(provider, request.model), Usage(estimate_input(request), request.max_tokens))
}

/// Whether a request is one this provider can serve.
pub fn check(provider: Provider, request: Request) -> Result(Nil, Failure) {
  let caps = provider.capabilities
  case
    list.contains(model_ids(provider), request.model),
    request.messages,
    request.max_tokens < 1 || request.max_tokens > max_output_tokens,
    request.output,
    request.tools
  {
    False, _, _, _, _ ->
      Error(Invalid(
        provider.id <> " has no model " <> request.model <> "; it has " <> string.join(model_ids(provider), ", "),
      ))
    _, [], _, _, _ -> Error(Invalid("a request needs at least one message"))
    _, _, True, _, _ ->
      Error(Invalid("max_tokens is 1 to " <> int.to_string(max_output_tokens)))
    _, _, _, Structured(_), _ if !caps.structured ->
      Error(Invalid(provider.id <> " does not give structured output"))
    _, _, _, _, [_, ..] if !caps.tools -> Error(Invalid(provider.id <> " does not call tools"))
    _, _, _, Structured(_), [_, ..] ->
      Error(Invalid("a request asks for structured output or offers tools, not both"))
    _, _, _, _, _ -> check_tools(request.tools, [])
  }
}

fn check_tools(tools: List(Tool), seen: List(String)) -> Result(Nil, Failure) {
  case tools {
    [] -> Ok(Nil)
    [t, ..rest] ->
      case t.name == "", list.contains(seen, t.name) {
        True, _ -> Error(Invalid("a tool needs a name"))
        _, True -> Error(Invalid("two tools are named " <> t.name))
        _, _ -> check_tools(rest, [t.name, ..seen])
      }
  }
}

/// Send a request through a provider. `cancelled` is asked before the
/// call and again before the reply is used; once it says yes the reply is
/// dropped and the call is `Cancelled`. The reply is checked: the model it
/// names, its output tokens, that structured output is data, and that
/// every tool call names a tool that was offered. The cost is the
/// provider's price for the usage it reported.
pub fn call(
  provider: Provider,
  complete: Complete,
  request: Request,
  cancelled: fn() -> Bool,
) -> Result(Reply, Failure) {
  use _ <- result_then(check(provider, request))
  case cancelled() {
    True -> Error(Cancelled)
    False -> {
      use reply <- result_then(complete(request))
      case cancelled() {
        True -> Error(Cancelled)
        False -> {
          use _ <- result_then(check_reply(request, reply))
          Ok(Reply(..reply, cost: cost(price(provider, request.model), reply.usage)))
        }
      }
    }
  }
}

fn check_reply(request: Request, reply: Reply) -> Result(Nil, Failure) {
  let offered = list.map(request.tools, fn(t) { t.name })
  case
    reply.model == request.model,
    reply.usage.output_tokens > request.max_tokens,
    reply.usage.input_tokens < 0 || reply.usage.output_tokens < 0,
    request.output,
    reply.content
  {
    False, _, _, _, _ ->
      Error(BadReply("asked for " <> request.model <> " and the reply came from " <> reply.model))
    _, True, _, _, _ ->
      Error(BadReply(
        "the reply used "
        <> int.to_string(reply.usage.output_tokens)
        <> " output tokens; the limit was "
        <> int.to_string(request.max_tokens),
      ))
    _, _, True, _, _ -> Error(BadReply("the reply reported negative tokens"))
    _, _, _, Structured(_), Data(_) -> Ok(Nil)
    _, _, _, Structured(_), _ -> Error(BadReply("structured output was asked for and the reply is not data"))
    _, _, _, PlainText, Data(_) -> Error(BadReply("text was asked for and the reply is data"))
    _, _, _, PlainText, ToolCalls(calls) ->
      case list.find(calls, fn(c) { !list.contains(offered, c.name) }) {
        Ok(c) -> Error(BadReply("the reply calls " <> c.name <> ", which was not offered"))
        Error(Nil) ->
          case calls {
            [] -> Error(BadReply("the reply asks for no tool call"))
            _ -> Ok(Nil)
          }
      }
    _, _, _, PlainText, Text(_) -> Ok(Nil)
  }
}

/// Embed texts with one of a provider's embedding models, through the
/// function `embedder` that reaches it.
pub fn embed(
  provider: Provider,
  embedder: fn(String, List(String)) -> Result(List(List(Float)), Failure),
  model: String,
  texts: List(String),
) -> Result(List(List(Float)), Failure) {
  case provider.capabilities.embeddings, list.contains(provider.embedding_models, model), texts {
    False, _, _ -> Error(Invalid(provider.id <> " does not make embeddings"))
    _, False, _ -> Error(Invalid(provider.id <> " has no embedding model " <> model))
    _, _, [] -> Ok([])
    True, True, _ -> {
      use vectors <- result_then(embedder(model, texts))
      case list.length(vectors) == list.length(texts) {
        True -> Ok(vectors)
        False -> Error(BadReply("asked for " <> int.to_string(list.length(texts)) <> " embeddings"))
      }
    }
  }
}

pub fn failure_text(f: Failure) -> String {
  case f {
    Invalid(m) -> m
    Unauthorized(m) -> "not authorized: " <> m
    RateLimited(m) -> "rate limited: " <> m
    Refused(m) -> "refused: " <> m
    Unavailable(m) -> "unavailable: " <> m
    BadReply(m) -> "bad reply: " <> m
    Cancelled -> "cancelled"
  }
}

pub fn stop_code(s: Stop) -> String {
  case s {
    Finished -> "finished"
    TokenLimit -> "token_limit"
  }
}

fn result_then(r: Result(a, Failure), next: fn(a) -> Result(b, Failure)) -> Result(b, Failure) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
