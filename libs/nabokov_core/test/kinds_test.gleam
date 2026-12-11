import nabokov_core/kinds

// `--as agent:researcher` is the form the help text gives; it must not be
// stored as `agent:agent:researcher`. Found by the event contracts (D0.4).
pub fn actor_codes_round_trip_test() {
  let assert "agent:researcher" = kinds.actor_code(kinds.parse_actor("agent:researcher"))
  let assert kinds.Agent("researcher") = kinds.parse_actor("agent:researcher")
  let assert "author" = kinds.actor_code(kinds.parse_actor("author"))
  let assert "system" = kinds.actor_code(kinds.parse_actor("system"))
  // A bare name is still an agent, as before.
  let assert kinds.Agent("mcp") = kinds.parse_actor("mcp")
}
