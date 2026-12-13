//// The AI providers this build of Nabokov knows (spec §30; N11).
////
//// A run that calls a model names it as `provider/model`, such as
//// `mock/mock-small`. Today only the deterministic mock exists: it runs on
//// this computer, needs no key and spends no money, so every test runs
//// offline (FR-AI-002, FR-AI-003). A real provider (N11.2) is added here,
//// with its own `complete` function, and is not local: private material
//// goes to it only with the author's permission (FR-AUT-005).

import gleam/list
import gleam/string
import glust_fs
import glust_fs/process
import nabokov/json_bridge
import nabokov_core/mock
import nabokov_core/provider.{type Failure, type Provider, type Reply, type Request}
import nabokov_core/text

pub fn all() -> List(Provider) {
  [mock.provider()]
}

/// Whether a provider runs on this computer, so nothing leaves it.
pub fn is_local(provider_id: String) -> Bool {
  provider_id == mock.id
}

/// Find `provider/model`: the provider and the model's own id.
pub fn find(model: String) -> Result(#(Provider, String), String) {
  case text.split_once(string.trim(model), "/") {
    Error(Nil) -> Error("a model is named provider/model, such as mock/mock-small, not " <> model)
    Ok(#(id, name)) ->
      case list.find(all(), fn(p) { p.id == id }) {
        Error(Nil) ->
          Error(
            "no AI provider "
            <> id
            <> "; this build knows "
            <> string.join(list.map(all(), fn(p) { p.id }), ", "),
          )
        Ok(p) ->
          case list.contains(provider.model_ids(p), name) {
            True -> Ok(#(p, name))
            False ->
              Error(id <> " has no model " <> name <> "; it has " <> string.join(provider.model_ids(p), ", "))
          }
      }
  }
}

/// Find an embedding model, `provider/model` (N12.3): the provider and the
/// model's own id.
pub fn find_embedding(model: String) -> Result(#(Provider, String), String) {
  case text.split_once(string.trim(model), "/") {
    Error(Nil) -> Error("an embedding model is named provider/model, such as mock/" <> mock.embedding_model <> ", not " <> model)
    Ok(#(id, name)) ->
      case list.find(all(), fn(p) { p.id == id }) {
        Error(Nil) ->
          Error(
            "no AI provider "
            <> id
            <> "; this build knows "
            <> string.join(list.map(all(), fn(p) { p.id }), ", "),
          )
        Ok(p) ->
          case p.embedding_models, list.contains(p.embedding_models, name) {
            [], _ -> Error(id <> " makes no embeddings")
            _, True -> Ok(#(p, name))
            models, False -> Error(id <> " has no embedding model " <> name <> "; it has " <> string.join(models, ", "))
          }
      }
  }
}

/// Embed texts with a provider's model. Only `provider.embed` should use
/// this, so the reply is checked.
pub fn embedder(provider_id: String) -> fn(String, List(String)) -> Result(List(List(Float)), Failure) {
  fn(model, texts) {
    case provider_id == mock.id {
      True -> mock.embed(model, texts)
      False -> Error(provider.Unavailable("no provider " <> provider_id <> " in this build"))
    }
  }
}

/// Send a request to a provider. Only `provider.call` should use this, so
/// the request and the reply are checked.
pub fn complete(provider_id: String, request: Request) -> Result(Reply, Failure) {
  case provider_id == mock.id {
    True ->
      case mock_rules() {
        Ok(rules) -> mock.complete(rules, request)
        Error(f) -> Error(f)
      }
    False -> Error(provider.Unavailable("no provider " <> provider_id <> " in this build"))
  }
}

/// A script can tell the mock what to answer: `NABOKOV_MOCK_RULES` names
/// a JSON file of rules (see `mock.rules_from_json`). With none set, the
/// mock answers as it always does. Only the mock reads it.
fn mock_rules() -> Result(List(mock.Rule), Failure) {
  case process.get_env("NABOKOV_MOCK_RULES") {
    Error(_) | Ok("") -> Ok([])
    Ok(path) ->
      case glust_fs.read_text(path) {
        Error(_) -> Error(provider.Invalid("cannot read the mock rules in " <> path))
        Ok(content) ->
          case json_bridge.parse(content) {
            Error(message) -> Error(provider.Invalid("the mock rules in " <> path <> " are not JSON: " <> message))
            Ok(value) ->
              case mock.rules_from_json(value) {
                Ok(rules) -> Ok(rules)
                Error(message) -> Error(provider.Invalid(message))
              }
          }
      }
  }
}

/// Every model this build knows, as `provider/model`.
pub fn model_names() -> List(String) {
  list.flat_map(all(), fn(p) { list.map(provider.model_ids(p), fn(m) { p.id <> "/" <> m }) })
}
