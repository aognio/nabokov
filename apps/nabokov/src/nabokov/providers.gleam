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

/// Send a request to a provider. Only `provider.call` should use this, so
/// the request and the reply are checked.
pub fn complete(provider_id: String, request: Request) -> Result(Reply, Failure) {
  case provider_id == mock.id {
    True -> mock.complete([], request)
    False -> Error(provider.Unavailable("no provider " <> provider_id <> " in this build"))
  }
}

/// Every model this build knows, as `provider/model`.
pub fn model_names() -> List(String) {
  list.flat_map(all(), fn(p) { list.map(provider.model_ids(p), fn(m) { p.id <> "/" <> m }) })
}
