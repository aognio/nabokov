import gleam/string

pub type Draft

pub type Final

pub type Text(stage) {
  Text(body: String)
}

pub fn draft(body: String) -> Text(Draft) {
  Text(body)
}

pub fn finish(text: Text(Draft)) -> Text(Final) {
  Text(string.trim(text.body))
}

pub fn publish(text: Text(Final)) -> String {
  "[" <> text.body <> "]"
}

pub fn length(text: Text(stage)) -> Int {
  string.length(text.body)
}
