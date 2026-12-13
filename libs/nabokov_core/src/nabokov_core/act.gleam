//// The act model: what Nabokov can do (spec §18; FR-ACT-001).
////
//// The world model says what is known; the act model says which operations
//// exist, what they need, what they change, what they cost, who may run
//// them and how a result is checked. The two are kept apart (ANNE-P016).
////
//// This module is the catalog of spec §18.2, as data. Each definition also
//// says honestly whether Nabokov can run it today, and how: some actions are
//// commands and MCP tools already, some only in part, and some (those that
//// need an AI model or the web) are defined but not built. Nothing here runs
//// an action; proposals (FR-ACT-002), autonomy policies (FR-ACT-003, 004)
//// and execution records (FR-ACT-005) build on these definitions later.

import gleam/list
import gleam/string
import nabokov_core/json.{type Json, JArray, JBool, JObject, JString}

/// Spec §18.3: an action improves knowledge, transforms material, or both.
pub type Dimension {
  Epistemic
  Pragmatic
  Both
}

pub fn dimension_code(d: Dimension) -> String {
  case d {
    Epistemic -> "epistemic"
    Pragmatic -> "pragmatic"
    Both -> "both"
  }
}

/// What the action needs to run.
pub type Capability {
  ReadRepository
  WriteRepository
  CallModel
  ReadWeb
}

pub fn capability_code(c: Capability) -> String {
  case c {
    ReadRepository -> "read_repository"
    WriteRepository -> "write_repository"
    CallModel -> "call_model"
    ReadWeb -> "read_web"
  }
}

/// Who may run the action, before any autonomy policy narrows it (N10.3).
pub type Authorization {
  /// The author or an agent.
  AnyActor
  /// An agent may propose it; it runs only after the author approves.
  AgentNeedsApproval
  /// Only the author; an agent is refused (FR-ACT-007, FR-CAN-002).
  AuthorOnly
}

pub fn authorization_code(a: Authorization) -> String {
  case a {
    AnyActor -> "any_actor"
    AgentNeedsApproval -> "agent_needs_approval"
    AuthorOnly -> "author_only"
  }
}

/// A rough cost, so a budget (FR-ACT-005) can be checked before running.
pub type Cost {
  /// Local work on the database only.
  Local
  /// Calls to an AI model: tokens, paid by the author's key.
  ModelTokens
  /// Requests to the web, and usually model tokens to read the results.
  WebAndModel
}

pub fn cost_code(c: Cost) -> String {
  case c {
    Local -> "local"
    ModelTokens -> "model_tokens"
    WebAndModel -> "web_and_model"
  }
}

pub type Reversibility {
  /// Undone by restoring a revision or changing a field back; history keeps
  /// both.
  Reversible
  /// Undone by another action (an unlink undoes a link); the events keep
  /// both.
  Compensable
  /// Reads only: nothing to undo.
  NothingToUndo
}

pub fn reversibility_code(r: Reversibility) -> String {
  case r {
    Reversible -> "reversible"
    Compensable -> "compensable"
    NothingToUndo -> "nothing_to_undo"
  }
}

pub type FieldType {
  Text
  TextList
  Count
  Flag
}

/// One input of an action. The input schema is JTD (RFC 8927).
pub type Field {
  Field(name: String, kind: FieldType, required: Bool, description: String)
}

/// Whether Nabokov can run the action today.
pub type Availability {
  /// Runs today, through these commands and MCP tools.
  Available(through: List(String))
  /// Runs in part: what works, and what does not yet.
  Partial(through: List(String), missing: String)
  /// Defined only; the backlog item that builds it.
  NotBuilt(planned: String)
}

pub fn availability_code(a: Availability) -> String {
  case a {
    Available(_) -> "available"
    Partial(_, _) -> "partial"
    NotBuilt(_) -> "not_built"
  }
}

pub type Action {
  Action(
    id: String,
    name: String,
    description: String,
    dimension: Dimension,
    /// Artifact kinds it applies to; empty means any kind.
    kinds: List(String),
    input: List(Field),
    preconditions: List(String),
    effects: List(String),
    side_effects: List(String),
    capabilities: List(Capability),
    authorization: Authorization,
    cost: Cost,
    reversibility: Reversibility,
    validation: String,
    availability: Availability,
  )
}

fn text(name: String, description: String) -> Field {
  Field(name, Text, True, description)
}

fn optional(name: String, kind: FieldType, description: String) -> Field {
  Field(name, kind, False, description)
}

const target = "the artifact, by number, alias or id"

fn base(id: String, name: String, description: String, dimension: Dimension) -> Action {
  Action(
    id: id,
    name: name,
    description: description,
    dimension: dimension,
    kinds: [],
    input: [text("artifact", target)],
    preconditions: ["the artifact exists in the project"],
    effects: [],
    side_effects: [],
    capabilities: [ReadRepository, WriteRepository],
    authorization: AnyActor,
    cost: Local,
    reversibility: Reversible,
    validation: "",
    availability: NotBuilt(""),
  )
}

const new_material = "new material is unverified and exploratory until the author says otherwise"

/// An action that writes new material made by a model (N11).
fn generative(id: String, name: String, description: String, effect: String, check: String) -> Action {
  Action(
    ..base(id, name, description, Pragmatic),
    input: [
      text("artifact", target),
      optional("instructions", Text, "What the author or agent wants from it."),
    ],
    effects: [effect, "a derivation link from the new artifact to the original"],
    side_effects: [new_material, "model tokens are spent"],
    capabilities: [ReadRepository, WriteRepository, CallModel],
    authorization: AgentNeedsApproval,
    cost: ModelTokens,
    validation: check,
    availability: NotBuilt("N11 (an AI provider)"),
  )
}

/// The initial catalog of spec §18.2, in the spec's order.
pub fn catalog() -> List(Action) {
  [
    Action(
      ..base("capture", "Capture", "Record a new fragment as an artifact, with its kind, tags, dates and where it came from.", Pragmatic),
      input: [
        text("kind", "the artifact kind"),
        text("title", "a short title"),
        text("content", "the text"),
        optional("tags", TextList, "tags such as character:Vera"),
      ],
      preconditions: ["the project exists", "the kind is a known artifact kind"],
      effects: ["a new artifact with revision 1", "an ArtifactCreated event"],
      side_effects: [new_material],
      validation: "the artifact reads back with the same text, and doctor passes",
      availability: Available(["nabokov add", "MCP artifact_create", "MCP capture_creative_contributions"]),
    ),
    Action(
      ..base("classify", "Classify", "Give an artifact its kind when it is first captured.", Epistemic),
      input: [text("artifact", target), text("kind", "the artifact kind")],
      effects: ["the artifact has the kind", "an event records it"],
      validation: "the artifact's kind reads back",
      availability: Available(["nabokov add --kind", "nabokov classify", "MCP artifact_create"]),
    ),
    Action(
      ..base("annotate", "Annotate", "Add tags and details to an artifact without changing its text.", Epistemic),
      input: [
        text("artifact", target),
        optional("tags", TextList, "tags to add, such as theme:exile"),
        optional("details", Text, "importance, subtype, language or editorial state"),
      ],
      effects: ["the artifact has the tags or details", "an event records each change"],
      validation: "the tags and details read back; the text and revision are unchanged",
      availability: Available(["nabokov tag", "nabokov set", "MCP artifact_update"]),
    ),
    Action(
      ..base("extract", "Extract", "Find the creative contributions in an imported conversation and hold each as a candidate, pointing at the exact part it came from, until the author keeps or discards it.", Pragmatic),
      input: [
        text("source", "the imported conversation, such as SRC-000004"),
        optional("instructions", Text, "What the author or agent wants from it."),
      ],
      preconditions: ["the source is an imported conversation"],
      effects: [
        "candidates that wait for the author's review",
        "a kept candidate becomes an artifact whose text is the quoted part, with a span saying where it came from",
      ],
      side_effects: [new_material, "model tokens are spent"],
      capabilities: [ReadRepository, WriteRepository, CallModel],
      authorization: AgentNeedsApproval,
      cost: ModelTokens,
      validation: "each candidate's quote appears exactly once in the message it names, and the author reviews each one",
      availability: Partial(
        [
          "nabokov run start extract --model mock/mock-small",
          "nabokov candidate keep",
          "nabokov add --from",
          "the web form under each message",
        ],
        "only the offline mock model exists until a real provider (N11.2)",
      ),
    ),
    Action(
      ..generative("summarize", "Summarize", "Write a short summary of an artifact or a composition as a new artifact.", "a new artifact holding the summary", "the author reads the summary against the original"),
      availability: Partial(
        ["nabokov run start summarize --model mock/mock-small"],
        "only the offline mock model exists until a real provider (N11.2); compositions are not summarized yet",
      ),
    ),
    generative("condense", "Condense", "Write a shorter version of an artifact, keeping its substance.", "a new artifact, linked with condenses", "the author compares the two; nothing in the original is changed"),
    generative("expand", "Expand", "Write a longer version of an artifact, adding detail or scene.", "a new artifact, linked with expands", "the author compares the two; nothing in the original is changed"),
    Action(
      ..base("split", "Split", "Divide one artifact into several, each keeping a link to the original.", Pragmatic),
      input: [text("artifact", target), text("parts", "where to divide the text")],
      effects: ["new artifacts, one per part", "a splits link from each part to the original"],
      side_effects: [new_material],
      reversibility: Compensable,
      validation: "the parts together hold the original text",
      availability: Partial(["nabokov add", "nabokov link … splits …"], "one command that divides the text is not built (backlog)"),
    ),
    Action(
      ..base("merge", "Merge", "Combine several artifacts into one, keeping links to each.", Pragmatic),
      input: [text("artifacts", "the artifacts to combine, in order"), text("title", "a title for the result")],
      preconditions: ["every artifact exists in the project"],
      effects: ["a new artifact", "a combines link from it to each original"],
      side_effects: [new_material, "the originals stay as they are"],
      reversibility: Compensable,
      validation: "the new artifact holds each original's text in order",
      availability: Partial(["nabokov add", "nabokov link … combines …"], "one command that combines the texts is not built (backlog)"),
    ),
    Action(
      ..base("link", "Link", "Record a typed relationship between two artifacts, such as inspired_by or contradicts.", Epistemic),
      input: [
        text("from", "the artifact the link starts from"),
        text("type", "the link type"),
        text("to", "the artifact it points to"),
        optional("note", Text, "why"),
      ],
      preconditions: ["both artifacts exist in the project", "the link does not exist yet"],
      effects: ["a link", "an ArtifactLinked event"],
      reversibility: Compensable,
      validation: "the link shows in related for both artifacts",
      availability: Available(["nabokov link", "MCP artifact_link"]),
    ),
    Action(
      ..base("unlink", "Unlink", "Remove a link between two artifacts. The event log keeps it.", Epistemic),
      input: [text("from", "the artifact the link starts from"), text("type", "the link type"), text("to", "the artifact it points to")],
      preconditions: ["the link exists"],
      effects: ["the link is gone from related", "an ArtifactUnlinked event"],
      authorization: AuthorOnly,
      reversibility: Compensable,
      validation: "related no longer shows it; events still do",
      availability: Available(["nabokov unlink"]),
    ),
    Action(
      ..base("compare", "Compare", "Show what differs between two texts.", Epistemic),
      input: [text("artifact", target), optional("other", Text, "a second artifact; without it, two revisions of the first")],
      effects: ["a line diff; nothing is changed"],
      capabilities: [ReadRepository],
      reversibility: NothingToUndo,
      validation: "the diff applied to the first text gives the second",
      availability: Partial(["nabokov diff"], "comparing two different artifacts is not built (backlog)"),
    ),
    Action(
      ..base("research", "Research", "Look for sources on a question and record what was found as research notes.", Epistemic),
      input: [text("question", "what to find out"), optional("artifact", Text, "the artifact that raised it")],
      preconditions: ["the author allows web research for the project"],
      effects: ["new research notes", "new sources for what was read"],
      side_effects: [new_material, "requests leave this computer", "model tokens are spent"],
      capabilities: [ReadRepository, WriteRepository, ReadWeb, CallModel],
      authorization: AgentNeedsApproval,
      cost: WebAndModel,
      validation: "each note cites a source that was actually read",
      availability: NotBuilt("N11 (an AI provider) and a web reader"),
    ),
    Action(
      ..base("verify", "Verify", "Check a claim, such as a date, against sources and record the result.", Epistemic),
      input: [text("artifact", target), text("claim", "what to check")],
      effects: ["a supports or contradicts link to the evidence", "the epistemic status may be proposed for change"],
      side_effects: ["requests leave this computer", "model tokens are spent"],
      capabilities: [ReadRepository, WriteRepository, ReadWeb, CallModel],
      authorization: AgentNeedsApproval,
      cost: WebAndModel,
      reversibility: Compensable,
      validation: "the evidence is a recorded source; author_confirmed stays the author's",
      availability: NotBuilt("N11 (an AI provider) and a web reader"),
    ),
    Action(
      ..base("contradict", "Contradict", "Record that one artifact contradicts another.", Epistemic),
      input: [text("from", "the artifact"), text("to", "the artifact it contradicts"), optional("note", Text, "how")],
      preconditions: ["both artifacts exist in the project"],
      effects: ["a contradicts link"],
      reversibility: Compensable,
      validation: "the link shows in related for both artifacts",
      availability: Available(["nabokov link … contradicts …", "MCP artifact_link"]),
    ),
    Action(
      ..base("reclassify", "Reclassify", "Change the kind of an artifact that already has one.", Epistemic),
      input: [text("artifact", target), text("kind", "the new kind")],
      preconditions: ["the artifact exists", "the new kind differs from the old"],
      effects: ["the artifact has the new kind", "an ArtifactReclassified event"],
      validation: "the kind reads back; the alias keeps its old prefix",
      availability: Available(["nabokov classify", "MCP artifact_update"]),
    ),
    generative("generate_variant", "Generate a variant", "Write another version of an artifact, such as a dialogue told differently.", "a new artifact, linked with derived_from", "the author compares the variant with the original"),
    Action(
      ..base("detect_inconsistency", "Detect an inconsistency", "Find material that disagrees: dates, statements, canon.", Epistemic),
      input: [optional("scope", Text, "a composition, an entity or the whole project")],
      preconditions: ["the project exists"],
      effects: ["a list of inconsistencies with their evidence; nothing is changed"],
      capabilities: [ReadRepository],
      reversibility: NothingToUndo,
      validation: "each reported inconsistency names the two records that disagree",
      availability: Partial(["nabokov contradictions", "MCP contradictions_list", "nabokov doctor (integrity)"], "it finds contradictions between statements; contradictions inside artifact text need a model"),
    ),
    Action(
      ..base("propose_composition", "Propose a composition", "Put artifacts in an order, as a scene, chapter or other composition.", Pragmatic),
      input: [text("title", "a title"), text("form", "scene, chapter, act and so on"), optional("artifacts", TextList, "the items, in order")],
      preconditions: ["the project exists", "every item exists in the project"],
      effects: ["a new composition with the items", "the artifacts themselves are unchanged"],
      reversibility: Compensable,
      validation: "composition show lists the items in order",
      availability: Available(["nabokov composition create", "nabokov composition add", "MCP composition_create", "MCP composition_add_item"]),
    ),
    Action(
      ..base("build_context", "Build a context", "Gather what a writing task needs into a ranked package within a token budget.", Epistemic),
      input: [
        text("objective", "the writing task"),
        optional("from", TextList, "the artifacts to start from"),
        optional("max_tokens", Count, "the budget"),
        optional("include_private", Flag, "include private items, if the author allows it"),
      ],
      preconditions: ["the project exists"],
      effects: ["a context package and the list of what was left out; nothing is changed"],
      capabilities: [ReadRepository],
      reversibility: NothingToUndo,
      validation: "the same request on the same data gives the same package",
      availability: Available(["nabokov context build", "MCP context_build", "the context inspector page"]),
    ),
    Action(
      ..base("suggest_connection", "Suggest a connection", "Propose a link between two artifacts that are not yet linked.", Epistemic),
      input: [text("artifact", target)],
      effects: ["a proposal in the inbox; no link is made until the author accepts"],
      side_effects: ["model tokens are spent"],
      capabilities: [ReadRepository, CallModel],
      authorization: AgentNeedsApproval,
      cost: ModelTokens,
      reversibility: NothingToUndo,
      validation: "the suggestion names both artifacts and why",
      availability: Partial(
        [
          "MCP action_propose (an AI client suggests it)", "the MCP prompt propose_connections",
          "nabokov opportunity discover (fixed rules, no model)",
          "nabokov subscription add (new material is compared when it arrives)",
        ],
        "suggestions from a model's reading of the text wait for a real AI provider (N11.2)",
      ),
    ),
    Action(
      ..base("request_approval", "Request approval", "Ask the author to decide something, such as making an artifact canon.", Pragmatic),
      input: [text("artifact", target), text("reason", "why it should be approved")],
      effects: [
        "for canon: the artifact is marked candidate, with a CanonChanged event and the reason",
        "for anything else: a pending proposal in the author's inbox",
      ],
      reversibility: Reversible,
      validation: "the canon page lists it as candidate, or the inbox lists the proposal",
      availability: Available([
        "nabokov canon REF candidate", "MCP artifact_set_canon (candidate)", "nabokov action propose",
        "MCP action_propose",
      ]),
    ),
    Action(
      ..base("promote_to_canon", "Promote to canon", "Approve an artifact as canon. Only the author decides this.", Pragmatic),
      input: [text("artifact", target), text("reason", "why")],
      preconditions: ["the artifact exists", "the actor is the author"],
      effects: ["the artifact is approved canon", "a CanonChanged event with the reason"],
      side_effects: ["context packages mark it [canon]"],
      authorization: AuthorOnly,
      validation: "an agent's attempt is refused and recorded as CanonChangeRefused",
      availability: Available(["nabokov canon REF approved"]),
    ),
  ]
}

/// Find a definition by its id ("build_context") or name, ignoring case,
/// spaces and dashes.
pub fn find(name: String) -> Result(Action, String) {
  let wanted = string.replace(string.replace(string.lowercase(string.trim(name)), "-", "_"), " ", "_")
  case list.find(catalog(), fn(a) { a.id == wanted }) {
    Ok(a) -> Ok(a)
    Error(_) ->
      Error(
        "no action is called " <> name <> "; the catalog has: "
        <> string.join(list.map(catalog(), fn(a) { a.id }), ", "),
      )
  }
}

/// May an agent run this action without asking (before policies, N10.3)?
pub fn agent_may_run(action: Action) -> Bool {
  action.authorization == AnyActor
}

fn field_type(kind: FieldType) -> Json {
  case kind {
    Text -> JObject([#("type", JString("string"))])
    TextList -> JObject([#("elements", JObject([#("type", JString("string"))]))])
    Count -> JObject([#("type", JString("uint32"))])
    Flag -> JObject([#("type", JString("boolean"))])
  }
}

/// The input schema in JTD (RFC 8927), with a description per field.
pub fn input_schema(action: Action) -> Json {
  let entry = fn(f: Field) {
    let assert JObject(parts) = field_type(f.kind)
    #(f.name, JObject(list.append(parts, [#("metadata", JObject([#("description", JString(f.description))]))])))
  }
  let required = list.filter(action.input, fn(f) { f.required })
  let optional = list.filter(action.input, fn(f) { !f.required })
  JObject(
    list.flatten([
      [#("properties", JObject(list.map(required, entry)))],
      case optional {
        [] -> []
        _ -> [#("optionalProperties", JObject(list.map(optional, entry)))]
      },
    ]),
  )
}

fn strings(items: List(String)) -> Json {
  JArray(list.map(items, JString))
}

pub fn availability_json(a: Availability) -> Json {
  case a {
    Available(through) -> JObject([#("status", JString("available")), #("through", strings(through))])
    Partial(through, missing) ->
      JObject([#("status", JString("partial")), #("through", strings(through)), #("missing", JString(missing))])
    NotBuilt(planned) -> JObject([#("status", JString("not_built")), #("planned", JString(planned))])
  }
}

/// The short form, for lists.
pub fn summary_json(action: Action) -> Json {
  JObject([
    #("id", JString(action.id)),
    #("name", JString(action.name)),
    #("dimension", JString(dimension_code(action.dimension))),
    #("authorization", JString(authorization_code(action.authorization))),
    #("cost", JString(cost_code(action.cost))),
    #("status", JString(availability_code(action.availability))),
  ])
}

/// The whole definition.
pub fn to_json(action: Action) -> Json {
  JObject([
    #("id", JString(action.id)),
    #("name", JString(action.name)),
    #("description", JString(action.description)),
    #("dimension", JString(dimension_code(action.dimension))),
    #("kinds", strings(action.kinds)),
    #("input_schema", input_schema(action)),
    #("preconditions", strings(action.preconditions)),
    #("effects", strings(action.effects)),
    #("side_effects", strings(action.side_effects)),
    #("capabilities", strings(list.map(action.capabilities, capability_code))),
    #("authorization", JString(authorization_code(action.authorization))),
    #("agent_may_run", JBool(agent_may_run(action))),
    #("cost", JString(cost_code(action.cost))),
    #("reversibility", JString(reversibility_code(action.reversibility))),
    #("validation", JString(action.validation)),
    #("availability", availability_json(action.availability)),
  ])
}
