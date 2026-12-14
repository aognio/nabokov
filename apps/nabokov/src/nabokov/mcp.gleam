//// `nabokov mcp`: the MCP server over stdio. It reads one JSON-RPC message
//// per line from standard input and writes each reply as one line on
//// standard output; logs go to standard error, as the transport requires.
//// The protocol itself lives in the library `mcp_protocol`; this module
//// holds Nabokov's tools and the read loop. Every tool goes through
//// `nabokov/service`, the same operations the command line uses
//// (FR-MCP-006), and acts as the agent named by the client (FR-MCP-008).
////
//// Glust cannot keep functions in a list yet, so the tools are described as
//// data in `server` and run by name in `call_tool`. A test checks that the
//// two lists agree.

import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import glust_fs/process
import glust_json.{type Json}
import glust_sqlite.{type Connection}
import mcp_protocol.{
  type Answer, type Call, type Server, type Session, type ToolOutcome, CallTool, GetPrompt, Invalid, ListResources,
  NotFound, PromptMessages, ReadResource, Resource, ResourceList, ResourceTemplate, ResourceText, Server, ToolAnswer,
  ToolSpec,
}
import glust_time
import nabokov/command_keys
import nabokov/json_bridge
import nabokov/ports
import nabokov/log
import nabokov/private_guard
import nabokov/prompts
import nabokov/service.{type Failure, Refused, Storage, Usage}
import nabokov/store.{type Project}
import nabokov_core/act
import nabokov_core/artifact.{type Artifact, NewArtifact}
import nabokov_core/context as context_package
import nabokov_core/composition
import nabokov_core/conversation
import nabokov_core/details
import nabokov_core/event.{type Context}
import nabokov_core/entity
import nabokov_core/filter.{Filter}
import nabokov_core/json as nabokov_json
import nabokov_core/kinds
import nabokov_core/link.{type Link}
import nabokov_core/privacy
import nabokov_core/inference
import nabokov_core/proposal
import nabokov_core/relationship
import nabokov_core/statement
import nabokov_core/contradiction
import nabokov_core/knowledge
import nabokov_core/semantic
import nabokov_core/source
import nabokov_core/span.{type Span}

const instructions = "Nabokov keeps the fragments of a novel (artifacts: ideas, scenes, notes, research) inside projects, with tags, dates and a full history. Every change you make is recorded under your client name as an agent. Find a project with project_list, then use artifact_search to find material before creating new artifacts, so you do not add the same idea twice. Refer to an artifact by its alias, such as IDE-000001 (the letters come from its kind) or by its number."

pub fn server(version: String) -> Server {
  Server(
    name: "nabokov",
    version: version,
    instructions: instructions,
    tools: list.map(tools(), with_idempotency_key),
    resource_templates: [
      ResourceTemplate(
        "nabokov://projects/{id}",
        "project",
        "A project and the list of its artifacts (alias, title, kind), as JSON.",
        json_type,
      ),
      ResourceTemplate("nabokov://artifacts/{id}", "artifact", "One artifact with its full text, as JSON.", json_type),
      ResourceTemplate(
        "nabokov://compositions/{id}",
        "composition",
        "One composition with its items in order, as JSON.",
        json_type,
      ),
    ],
    prompts: prompts.specs(),
  )
}

const json_type = "application/json"

fn tools() -> List(mcp_protocol.ToolSpec) {
  [
    ToolSpec(
      name: "project_list",
      description: "List every project in this database: name, id and when it was created.",
      input_schema: object_schema([], []),
    ),
    ToolSpec(
      name: "project_get",
      description: "Get one project by name, with how many artifacts it holds.",
      input_schema: object_schema([#("project", string_schema("The project's name."))], ["project"]),
    ),
    ToolSpec(
      name: "project_create",
      description: "Create a new, empty project. The name and the short name must be new. Other tools take either one as `project`.",
      input_schema: object_schema(
        [
          #("name", string_schema("A name for the project.")),
          #(
            "slug",
            string_schema(
              "A short name: 1 to 60 of a to z, 0 to 9 and hyphens. Left out, it is made from the name (My novel gives my-novel).",
            ),
          ),
        ],
        ["name"],
      ),
    ),
    ToolSpec(
      name: "artifact_create",
      description: "Save a new artifact (a fragment of the novel or a note about it) in a project. Returns its alias, such as IDE-000007. Saving the same text twice is allowed; the result then names the artifacts that already hold it. With source_span, the artifact points at the exact part of a source it came from, such as part of a message in an imported conversation.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("kind", enum_schema("What sort of artifact this is.", list.map(kinds.all_kinds(), kinds.kind_code))),
          #("title", string_schema("A short title.")),
          #("content", string_schema("The text itself. May be left out with source_span: the quoted part becomes the text.")),
          #(
            "epistemic",
            enum_schema("How sure it is. Default: unverified. `author_confirmed` is the author's to set; an agent is refused.", epistemic_codes()),
          ),
          #("tags", tags_schema()),
          #("source_span", source_span_schema()),
        ],
        ["project", "kind", "title"],
      ),
    ),
    ToolSpec(
      name: "artifact_get",
      description: "Get one artifact with its full text, tags, dates, details and source spans (where it came from).",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "artifact_search",
      description: "Find artifacts in a project. With `query`, a full-text search over titles and text, each hit with a snippet; without it, every artifact. `kind` and `tags` narrow either one. A `query` with no `kind` or `tags` also searches sources and the messages of imported conversations, returned as `sources` (each with its source alias, message number and snippet).",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("query", string_schema("Words to search for. Leave out to list everything.")),
          #("kind", enum_schema("Only artifacts of this kind.", list.map(kinds.all_kinds(), kinds.kind_code))),
          #("tags", tags_schema()),
          #("limit", integer_schema("With `query`: how many hits to return, best first, 1 to 1000. Default 50. `total` says how many match; it stops counting at 1001, so 1001 means more than 1000.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "artifact_update",
      description: "Change an artifact. A new title or text makes a new revision and keeps the old one in its history; `kind` reclassifies it; `add_tags` and `remove_tags` change its tags. Give at least one change. All changes are saved together, or none if one is refused.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
          #("title", string_schema("A new title.")),
          #("content", string_schema("The new full text. It replaces the old text, which stays in the history.")),
          #("kind", enum_schema("A new kind.", list.map(kinds.all_kinds(), kinds.kind_code))),
          #("add_tags", tags_schema()),
          #("remove_tags", tags_schema()),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "artifact_link",
      description: "Link two artifacts, such as a scene that expands an idea. It reads as `from`, then `type`, then `to`. An artifact cannot link to itself, and the same open link cannot be made twice.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("from", string_schema("The artifact the link starts at (alias, number or id).")),
          #("type", enum_schema("How `from` relates to `to`.", list.map(link.all_types(), link.type_code))),
          #("to", string_schema("The artifact the link points to (alias, number or id).")),
          #("note", string_schema("Why they are linked, in a sentence.")),
          #(
            "epistemic",
            enum_schema("How sure the link is. Default: unverified. `author_confirmed` is the author's to set; an agent is refused.", epistemic_codes()),
          ),
        ],
        ["project", "from", "type", "to"],
      ),
    ),
    ToolSpec(
      name: "artifact_get_related",
      description: "Find what an artifact is connected to: its open links, and the artifacts reachable through links within `depth` steps (1 to 5, default 1), each with its distance.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
          #("type", enum_schema("Follow only links of this type.", list.map(link.all_types(), link.type_code))),
          #("depth", integer_schema("How many links away to look, 1 to 5. Default: 1.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "artifact_get_history",
      description: "Every revision of an artifact's title and text, oldest first, with who made it and when.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "artifact_set_canon",
      description: "Change an artifact's canon status, with a reason. You may propose material as exploratory or candidate. Approved, rejected and superseded are the author's decisions: such a request is refused, and the refusal is recorded for the author to see.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
          #("status", enum_schema("The new canon status.", list.map(kinds.all_canon(), kinds.canon_code))),
          #("reason", string_schema("Why, in a sentence. Required.")),
        ],
        ["project", "reference", "status", "reason"],
      ),
    ),
    ToolSpec(
      name: "source_create",
      description: "Register a source the novel draws on (a book, article, interview, web page). Returns its alias, such as SRC-000001. Only write what you know: blank fields stay empty and nothing is guessed.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("title", string_schema("The source's title.")),
          #("type", enum_schema("What sort of source it is.", list.map(source.all_types(), source.type_code))),
          #("author", string_schema("Who wrote or made it.")),
          #("date", string_schema("When it was published: YYYY, YYYY-MM or YYYY-MM-DD.")),
          #("url", string_schema("Where to find it, an http or https address.")),
          #("notes", string_schema("Anything else worth keeping about it.")),
        ],
        ["project", "title", "type"],
      ),
    ),
    ToolSpec(
      name: "capture_creative_contributions",
      description: "Save many contributions in one call, for example the ideas, notes and scene drafts you found in a conversation. Each item is checked first: if any item is wrong, nothing is saved and the error names the item (\"item 3: ...\"). Items may link to each other with \"#2\" (the second item) or to saved artifacts by alias. Returns the aliases assigned, in item order. Search first so you do not add what is already there.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #(
            "items",
            glust_json.Object([
              #("type", glust_json.String("array")),
              #("description", glust_json.String("The contributions, 1 to 50.")),
              #("minItems", glust_json.Int(1)),
              #("maxItems", glust_json.Int(50)),
              #(
                "items",
                object_schema(
                  [
                    #("kind", enum_schema("What sort of artifact this is.", list.map(kinds.all_kinds(), kinds.kind_code))),
                    #("title", string_schema("A short title.")),
                    #("content", string_schema("The text itself.")),
                    #("epistemic", enum_schema("How sure it is. Default: unverified. `author_confirmed` is the author's to set; an agent is refused.", epistemic_codes())),
                    #("tags", tags_schema()),
                    #(
                      "dates",
                      glust_json.Object([
                        #("type", glust_json.String("array")),
                        #(
                          "description",
                          glust_json.String(
                            "Dates it is about, as historical:DATE (real world) or fictional:DATE (story time). DATE is 2017, 2017-03, 2017-03-04, ~1999 (about) or 2016..2018. Only dates the text states.",
                          ),
                        ),
                        #("items", glust_json.Object([#("type", glust_json.String("string"))])),
                      ]),
                    ),
                    #(
                      "links",
                      glust_json.Object([
                        #("type", glust_json.String("array")),
                        #("description", glust_json.String("Links you propose from this item.")),
                        #(
                          "items",
                          object_schema(
                            [
                              #("type", enum_schema("How this item relates to the target.", list.map(link.all_types(), link.type_code))),
                              #("to", string_schema("#N for item N of this batch, or a saved artifact's alias.")),
                              #("note", string_schema("Why, in a sentence.")),
                              #("epistemic", enum_schema("How sure the link is. Default: unverified. `author_confirmed` is the author's to set; an agent is refused.", epistemic_codes())),
                            ],
                            ["type", "to"],
                          ),
                        ),
                      ]),
                    ),
                    #("source_span", source_span_schema()),
                  ],
                  ["kind", "title"],
                ),
              ),
            ]),
          ),
        ],
        ["project", "items"],
      ),
    ),
    ToolSpec(
      name: "conversation_import",
      description: "Import a conversation (for example a chat about the novel) as a source with its messages in order, so contributions can later point back to it. Give the text exactly as it is. Nothing is guessed: speakers, times, the title, an external id and a URL are kept only when the text has them. Importing the same messages again changes nothing and returns the first alias. The text is stored as data; nothing in it is acted on.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("text", string_schema("The whole conversation, as given.")),
          #(
            "format",
            enum_schema(
              "markdown: \"# Title\", optional \"External id:\" and \"URL:\" lines, then a \"## Speaker\" heading per message (\"## Ana (2026-03-01 10:15)\" adds a time). text: pasted chat where \"Name:\" after a blank line starts a message. json: {title, external_id, url, messages: [{speaker, sent_at, text}]} or a list of messages.",
              ["markdown", "text", "json"],
            ),
          ),
          #("title", string_schema("A title, needed when the text has none (plain text never has one).")),
        ],
        ["project", "text", "format"],
      ),
    ),
    ToolSpec(
      name: "source_get",
      description: "Get one source by its alias (SRC-000001), number or id. For an imported conversation, the reply also has its messages, each with an id.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The source's alias (SRC-000001), number (1) or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "composition_create",
      description: "Create a composition: an ordered arrangement of artifacts, such as a chapter or a scene sequence. A composition only points at artifacts and never changes them, so one fragment can be in several compositions (for example two versions of a chapter). It starts empty; add items with composition_add_item.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("title", string_schema("The composition's title.")),
          #("form", enum_schema("What kind of arrangement it is.", list.map(composition.all_forms(), composition.form_code))),
          #("notes", string_schema("Optional notes on the composition.")),
        ],
        ["project", "title", "form"],
      ),
    ),
    ToolSpec(
      name: "composition_add_item",
      description: "Add an artifact to a composition, at the end or at a position. The item follows the artifact's latest revision unless pinned to one revision. Items are named by position, from 1. Nothing about the artifact changes. The author reorders and removes items. To put a composition inside another (a chapter inside an act), give its alias, CMP-000002, as the artifact; it is not pinned, and a composition never holds itself, directly or through the ones it holds (FR-CMP-005).",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("composition", string_schema("The composition's alias (CMP-000001), number or id.")),
          #("artifact", string_schema("The artifact's alias (SCN-000012), number or id, or a composition's alias (CMP-000002) to hold that composition.")),
          #("position", integer_schema("Where to put it, from 1. Leave out to add at the end.")),
          #("pinned_revision", integer_schema("Pin to this revision of the artifact. Leave out to follow the latest.")),
          #("note", string_schema("Optional note on why this item is here.")),
        ],
        ["project", "composition", "artifact"],
      ),
    ),
    ToolSpec(
      name: "composition_get",
      description: "Get a composition with its items in order. Each item gives the artifact, the revision shown (the pinned one, else the latest), the latest revision and the item's note. Leave out composition to list the project's compositions.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("composition", string_schema("The composition's alias (CMP-000001), number or id.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "entity_get",
      description: "Find entities of the codex: the people, characters, places, organizations and ideas the novel is about, each real or fictional. Give reference for one entity (CHR-000001, 1 or its id), query to search every name (canonical names, aliases, historical names and external ids; case and spacing do not count), or neither to list them, optionally of one kind. Each entity comes with the artifacts that mention it and how each was attached.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("One entity: its alias (CHR-000001), number or id.")),
          #("query", string_schema("Words to find in any of the entity's names.")),
          #("kind", enum_schema("Only entities of this kind.", list.map(entity.all_kinds(), entity.kind_code))),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "entity_create",
      description: "Create an entity of the codex. A real person and their fictional version are two entities: create the fictional one with based_on naming the real one; entities are never merged. Search first with entity_get, so that an entity is not made twice.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("kind", enum_schema("What the entity is.", list.map(entity.all_kinds(), entity.kind_code))),
          #("name", string_schema("The canonical name.")),
          #("reality", enum_schema("Whether it is real or fictional.", ["real", "fictional"])),
          #("aliases", string_array_schema("Other names it goes by.")),
          #("historical_names", string_array_schema("Names it had before.")),
          #("external_ids", string_array_schema("Ids in other catalogues, such as a Wikidata id.")),
          #("notes", string_schema("Optional notes.")),
          #("based_on", string_schema("For a fictional entity: the real entity it is based on (PER-000001, number or id).")),
        ],
        ["project", "kind", "name", "reality"],
      ),
    ),
    ToolSpec(
      name: "entity_mention",
      description: "Record that an artifact mentions an entity. Nothing about the artifact changes. A mention already recorded is refused.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("entity", string_schema("The entity's alias (CHR-000001), number or id.")),
          #("artifact", string_schema("The artifact's alias (SCN-000012), number or id.")),
        ],
        ["project", "entity", "artifact"],
      ),
    ),
    ToolSpec(
      name: "relationship_create",
      description: "Record a relationship between two entities of the codex, such as \"Marek is loyal to Ilse\", in one world, with an optional period and evidence. The world says where it holds: real, fictional, reader (what the reader knows), belief:CHR-000001 (what that character or person believes) or possible:NAME. Left out, it is real when both entities are real, else fictional. To replace a relationship, give supersedes; nothing is deleted.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("subject", string_schema("The entity it starts from: alias (CHR-000001), number or id.")),
          #("predicate", string_schema("What links them, in words: \"is loyal to\". Stored as is_loyal_to.")),
          #("object", string_schema("The other entity: alias, number or id.")),
          #("mutual", boolean_schema("True when it holds both ways. Default false.")),
          #("world", string_schema("real, fictional, reader, belief:ENTITY or possible:NAME.")),
          #("status", enum_schema("How sure it is. Default: unverified.", epistemic_codes())),
          #("valid_from", string_schema("When it starts, as a fuzzy date: 2017, 2017-11, ~2017, 2016..2018, before 2018.")),
          #("valid_to", string_schema("When it ends, as a fuzzy date.")),
          #("context", string_schema("A short note on the circumstances.")),
          #("evidence", string_array_schema("Artifacts (NOT-000184) or sources (SRC-000032) that back it.")),
          #("confidence", integer_schema("Whole percent, 0 to 100.")),
          #("supersedes", string_schema("The relationship this one replaces (REL-000001).")),
        ],
        ["project", "subject", "predicate", "object"],
      ),
    ),
    ToolSpec(
      name: "relationship_get",
      description: "Get one relationship with its entities, world, period, status and evidence.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The relationship's alias (REL-000001), number or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "relationship_list",
      description: "List current relationships, optionally of one entity, in one world or holding at one time. Superseded ones are left out unless include_superseded is true. Possible worlds (possible:NAME) are left out unless one is named or with_possible is true.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("entity", string_schema("Only relationships this entity is in, as subject or object.")),
          #("world", string_schema("Only this world: real, fictional, reader, belief:ENTITY or possible:NAME.")),
          #("with_possible", boolean_schema("With no world named, show the possible worlds too; they are left out by default (FR-STM-003). Default false.")),
          #("at", string_schema("Only those that can hold at this time, a fuzzy date.")),
          #("include_superseded", boolean_schema("Keep superseded relationships too. Default false.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "statement_create",
      description: "Assert a fact about an entity in one world: a subject, a predicate and either an object entity or a plain value, such as EVT-000003 took_place_in \"a private room\". Set negated to say that it does not hold there, so a claim true in the fiction and false in a character's beliefs is two statements. Evidence is marked as supporting or contradicting it. To replace a statement, give supersedes; nothing is deleted.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("subject", string_schema("The entity it is about: alias (CHR-000001), number or id.")),
          #("predicate", string_schema("What is said, in words: \"took place in\". Stored as took_place_in.")),
          #("object", string_schema("An entity as the object. Give object or value, not both.")),
          #("value", string_schema("A plain value as the object, up to 500 characters.")),
          #("negated", boolean_schema("True when the statement says this does not hold. Default false.")),
          #("world", string_schema("real, fictional, reader, belief:ENTITY or possible:NAME.")),
          #("status", enum_schema("How sure it is. Default: unverified.", epistemic_codes())),
          #("valid_from", string_schema("When it starts to hold, as a fuzzy date.")),
          #("valid_to", string_schema("When it stops holding, as a fuzzy date.")),
          #("context", string_schema("A short note on the circumstances.")),
          #("supports", string_array_schema("Artifacts or sources that support it.")),
          #("contradicts", string_array_schema("Artifacts or sources that contradict it.")),
          #("confidence", integer_schema("Whole percent, 0 to 100.")),
          #("supersedes", string_schema("The statement this one replaces (STM-000001).")),
          #("basis", enum_schema(
            "In a belief world or the reader's world only: how they came to it. could_discover means they do not hold it yet but could find it out.",
            list.map(statement.all_bases(), statement.basis_code),
          )),
          #("told_by", string_schema("With basis told: the character or person who told them.")),
        ],
        ["project", "subject", "predicate"],
      ),
    ),
    ToolSpec(
      name: "statement_get",
      description: "Get one statement with its entities, world, period, status and evidence for and against.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The statement's alias (STM-000001), number or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "statement_search",
      description: "Find current statements: words in the predicate, value or context, and optionally one entity, one world or one time. With no query it lists them. Superseded ones are left out unless include_superseded is true. Possible worlds (possible:NAME) are left out unless one is named or with_possible is true.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("query", string_schema("Words to find in the predicate, value or context.")),
          #("entity", string_schema("Only statements about this entity, as subject or object.")),
          #("world", string_schema("Only this world: real, fictional, reader, belief:ENTITY or possible:NAME.")),
          #("with_possible", boolean_schema("With no world named, show the possible worlds too; they are left out by default (FR-STM-003). Default false.")),
          #("at", string_schema("Only those that can hold at this time, a fuzzy date.")),
          #("include_superseded", boolean_schema("Keep superseded statements too. Default false.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "contradictions_list",
      description: "List statements that cannot all hold (FR-STM-005): opposite claims in one world (one says it holds, the other that it does not, at overlapping times), two plain values for one subject and predicate in one world (this may be a conflict: some predicates take more than one value), and statements that some evidence contradicts. Statements in different worlds never conflict. Reads only; nothing is changed.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("entity", string_schema("Only statements about this entity, as subject or object.")),
          #("world", string_schema("Only this world: real, fictional, reader, belief:ENTITY or possible:NAME.")),
          #("with_possible", boolean_schema("With no world named, show the possible worlds too; they are left out by default (FR-STM-003). Default false.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "world_list",
      description: "List the worlds that hold current relationships or statements, with how many of each: real, fictional, reader, each character's beliefs, then the named possible worlds (experiments such as another ending), which canon views and context packages leave out (FR-STM-003). Reads only.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("entity", string_schema("Only worlds with material about this entity.")),
        ],
        ["project"],
      ),
    ),
    ToolSpec(
      name: "knowledge_compare",
      description: "Compare what one character or person believes, or what the reader knows so far, with what is true in the fiction (spec 15.3). Each of their statements is: knows (the fiction agrees), suspects_rightly, mistaken (the fiction says otherwise), unconfirmed (the fiction does not say) or within_reach (they could find it out); each fictional statement they hold nothing about is unaware. Possible worlds and superseded statements are left out. Reads only.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("holder", string_schema("A character or person (CHR-000001, a name or an id), or reader.")),
        ],
        ["project", "holder"],
      ),
    ),
    ToolSpec(
      name: "meaning_search",
      description: "Find artifacts close in meaning to some words, best first, with a score from -1 to 1 (FR-SRCH-007). Search by meaning is optional and off by default: it works only after the author has built its index with an embedding model (nabokov meaning index); otherwise the answer says so. Artifacts changed since they were indexed are left out and counted as stale. For exact words, use artifact_search. Reads only.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("query", string_schema("What to look for, in plain words.")),
          #("model", string_schema("The embedding model, provider/model, such as mock/mock-embed. Optional when only one is indexed.")),
          #("limit", integer_schema("How many artifacts at most, 1 to 100. Default 10.")),
        ],
        ["project", "query"],
      ),
    ),
    ToolSpec(
      name: "context_build",
      description: "Build a context package for one writing task, such as drafting the next scene. Give an objective and the artifacts to start from; the package adds what they link to, what shares their tags and the author's constraints and principles, ranked by fixed rules, within a token budget. The same request on the same data gives the same package. Approved items are marked [canon] and the rest [exploratory]; rejected, superseded and private items are left out unless asked for (private ones only if the author has allowed AI tools to read private material), and every omission is listed with its reason. Returns the package as Markdown text and as JSON.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("objective", string_schema("What the context is for, such as \"draft the scene after the storm\".")),
          #("artifacts", string_array_schema("Artifacts to start from, by alias (SCN-000012), number or id.")),
          #("tags", tags_schema()),
          #("kinds", string_array_schema("Only gather these kinds around the starting artifacts, such as research_note. Starting artifacts and the author's constraints always stay.")),
          #("depth", integer_schema("How many link steps to follow from the starting artifacts, 0 to 5. Default 1.")),
          #("max_context_tokens", integer_schema("The token budget, 200 to 200000. Default 4000. Tokens are estimated at four characters each.")),
          #("include_private", boolean_schema("Include private and autobiographical items. Refused unless the author has allowed AI tools to read private material. Default false.")),
        ],
        ["project", "objective"],
      ),
    ),
    ToolSpec(
      name: "action_list",
      description: "List the actions of the act model (FR-ACT-001): what each does, whether it reads or changes the work, who may run it, what it costs and whether it is built yet. Actions are proposed with action_propose; nothing here runs one.",
      input_schema: object_schema(
        [
          #("status", enum_schema("Only actions with this status. Default all.", ["available", "partial", "not_built"])),
          #("dimension", enum_schema("Only epistemic (it changes what is known), pragmatic (it changes the work) or both. Default all.", ["epistemic", "pragmatic", "both"])),
        ],
        [],
      ),
    ),
    ToolSpec(
      name: "action_propose",
      description: "Propose an action to the author without running it (FR-ACT-002), such as suggesting a connection between two notes. Give the action's name from action_list, why, what you observed, the benefit and the risks. The proposal waits in the author's inbox; only the author can accept or decline it, and accepting does not run anything yet. You may withdraw your own proposal later. Naming private material is refused unless the author has allowed AI tools to read it.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("action", string_schema("The action's name, such as suggest_connection.")),
          #("targets", string_array_schema("Artifacts it would act on, by alias (NOT-000012), number or id. At most 20.")),
          #("motivation", string_schema("Why you propose it, up to 2000 characters.")),
          #("observations", string_array_schema("What you saw that led to it. At most 20.")),
          #("benefit", string_schema("What the author would gain.")),
          #("cost", string_schema("What it would cost. Default: the action's own cost, such as local or model_tokens.")),
          #("risks", string_array_schema("What could go wrong. At most 20.")),
        ],
        ["project", "action", "motivation"],
      ),
    ),
    ToolSpec(
      name: "author_infer",
      description: "Record a hypothesis about the author (FR-AUT-002): a preference, intention or constraint you inferred from their work, with the evidence it rests on. It is kept apart from what the author said, shown to them as not confirmed, and never overrides a confirmed item (FR-AUT-003): if it differs from one, name it in differs_from and it is left out of context packages while that item holds. Only the author confirms, edits or rejects it; you may revoke your own. A text the author already rejected is refused. Evidence that is private material is refused unless the author has allowed AI tools to read it.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("text", string_schema("What you infer about the author, up to 1000 characters.")),
          #("evidence", string_array_schema("What it rests on: artifacts by alias, number or id, or feedback (FBK-000001), proposals (PRP-000001) or runs (RUN-000001). At least 1, at most 20.")),
          #("kind", string_schema("preference, current_intention, long_term_intention or constraint. Default preference.")),
          #("scope", string_schema("Where it applies, such as dialogue or chapter 3. Default: the whole work.")),
          #("differs_from", string_array_schema("Confirmed author items (AUT-000001) it differs from. At most 10.")),
        ],
        ["project", "text", "evidence"],
      ),
    ),
  ]
}

/// The names of the tools `server` lists, for the test that every one of
/// them is handled.
pub fn tool_names() -> List(String) {
  list.map(tools(), fn(tool) { tool.name })
}

/// Serve until standard input ends.
pub fn serve(db: Connection, version: String) -> Nil {
  log.info("mcp ready", [#("transport", glust_json.String("stdio")), #("version", glust_json.String(version))])
  serve_loop(db, server(version), mcp_protocol.new_session())
}

fn serve_loop(db: Connection, server: Server, session: Session) -> Nil {
  case process.read_line() {
    Error(Nil) -> log.info("mcp stopping", [#("reason", glust_json.String("input closed"))])
    Ok("") -> serve_loop(db, server, session)
    Ok(line) -> {
      let #(session, reply) =
        mcp_protocol.handle_line(server, session, line, fn(session, request) { answer(db, session, request) })
      case reply {
        Some(text) -> io.println(text)
        None -> Nil
      }
      serve_loop(db, server, session)
    }
  }
}

/// Answer one request: a tool call, a resource or a prompt.
pub fn answer(db: Connection, session: Session, request: Call) -> Answer {
  case request {
    CallTool(name, arguments) -> {
      let ctx = service.context(actor(session))
      let started = glust_time.now_ms()
      let outcome = call_tool_as(db, ctx, name, arguments)
      log.info("tool call", [
        #("tool", glust_json.String(name)),
        #("correlation_id", glust_json.String(ctx.correlation_id)),
        #("outcome", glust_json.String(outcome_name(outcome))),
        #("ms", glust_json.Int(glust_time.now_ms() - started)),
      ])
      ToolAnswer(outcome)
    }
    ListResources -> list_resources(db)
    ReadResource(uri) -> read_resource(db, uri)
    GetPrompt(name, arguments) ->
      case prompts.messages(name, arguments) {
        Ok(#(description, messages)) -> PromptMessages(description, messages)
        Error(Nil) -> Invalid("unknown prompt: " <> name)
      }
  }
}

/// The log's word for how a tool call ended (NFR-019).
fn outcome_name(outcome: ToolOutcome) -> String {
  case outcome {
    mcp_protocol.ToolText(_, _) -> "ok"
    mcp_protocol.ToolFailed(_) -> "failed"
    mcp_protocol.BadArguments(_) -> "bad_arguments"
    mcp_protocol.NoSuchTool -> "no_such_tool"
  }
}

// Resources (FR-MCP-004): read-only views of projects and artifacts. -------

fn list_resources(db: Connection) -> Answer {
  case service.list_projects(db) {
    Error(f) -> Invalid(service.failure_message(f))
    Ok(projects) ->
      ResourceList(
        list.map(projects, fn(p) {
          Resource(project_uri(p), p.name, "The project " <> p.name <> " and its artifacts.", json_type)
        }),
      )
  }
}

fn read_resource(db: Connection, uri: String) -> Answer {
  case string.split(uri, "/") {
    ["nabokov:", "", "projects", id] -> read_project(db, uri, id)
    ["nabokov:", "", "artifacts", id] -> read_artifact(db, uri, id)
    ["nabokov:", "", "compositions", id] -> read_composition(db, uri, id)
    _ -> NotFound("Resource not found: " <> uri)
  }
}

fn read_project(db: Connection, uri: String, id: String) -> Answer {
  case service.list_projects(db) {
    Error(f) -> Invalid(service.failure_message(f))
    Ok(projects) ->
      case list.find(projects, fn(p) { p.id == id }) {
        Error(Nil) -> NotFound("Resource not found: " <> uri)
        Ok(project) ->
          case service.list_artifacts(db, project, filter.everything()) {
            Error(f) -> Invalid(service.failure_message(f))
            Ok(found) ->
              private_resource(
                db,
                project.id,
                uri,
                  with_fields(project_json(project), [
                    #(
                      "artifacts",
                      glust_json.Array(
                        list.map(found, fn(a) {
                          glust_json.Object([
                            #("alias", glust_json.String(artifact.alias(a))),
                            #("id", glust_json.String(a.id)),
                            #("uri", glust_json.String("nabokov://artifacts/" <> a.id)),
                            #("title", glust_json.String(a.title)),
                            #("kind", glust_json.String(kinds.kind_code(a.kind))),
                          ])
                        }),
                      ),
                    ),
                  ]),
              )
          }
      }
  }
}

fn read_artifact(db: Connection, uri: String, id: String) -> Answer {
  case service.find_anywhere(db, id) {
    Ok(found) -> private_resource(db, found.project_id, uri, artifact_json(found))
    Error(_) -> NotFound("Resource not found: " <> uri)
  }
}

fn read_composition(db: Connection, uri: String, id: String) -> Answer {
  case service.find_composition_anywhere(db, id) {
    Ok(#(project, c)) ->
      case service.view_composition(db, project, c) {
        Ok(views) -> private_resource(db, project.id, uri, json_bridge.to_glue(service.composition_json(c, views)))
        Error(f) -> Invalid(service.failure_message(f))
      }
    Error(_) -> NotFound("Resource not found: " <> uri)
  }
}

/// A resource passes the same guard as a tool answer (FR-AUT-005).
fn private_resource(db: Connection, project_id: String, uri: String, value: Json) -> Answer {
  case service.withheld_from_agents(db, project_id) {
    Error(f) -> Invalid(service.failure_message(f))
    Ok(ids) ->
      case private_guard.scrub(value, ids) {
        private_guard.Kept(kept, _) -> ResourceText(uri, json_type, glust_json.to_string(kept))
        private_guard.Private -> NotFound("Resource not found: " <> uri <> " is private material (FR-AUT-005)")
      }
  }
}

fn project_uri(p: Project) -> String {
  "nabokov://projects/" <> p.id
}

/// Run one tool by name. A tool that changes something may carry
/// `idempotency_key` (FR-EVT-009): see `call_once`. Only those tools list
/// it, so the argument check refuses it on the others first.
pub fn call_tool(db: Connection, session: Session, name: String, arguments: Json) -> ToolOutcome {
  call_tool_as(db, service.context(actor(session)), name, arguments)
}

/// One tool call under one context, so every event it writes and its log
/// line share one correlation id (NFR-019).
pub fn call_tool_as(db: Connection, ctx: Context, name: String, arguments: Json) -> ToolOutcome {
  case command_keys.take_key(arguments) {
    Error(message) -> mcp_protocol.BadArguments(message)
    Ok(#(Some(key), rest)) ->
      case writes(name) {
        True -> call_once(db, ctx, name, key, rest)
        False -> run_tool(db, ctx, name, rest)
      }
    Ok(#(None, rest)) -> run_tool(db, ctx, name, rest)
  }
}

fn run_tool(db: Connection, ctx: Context, name: String, arguments: Json) -> ToolOutcome {
  case level_gate(db, ctx, name, arguments) {
    Error(refusal) -> refusal
    Ok(Nil) -> call_allowed(db, ctx, name, arguments)
  }
}

type Once {
  First(ToolOutcome)
  Repeat(command_keys.Kept)
}

/// FR-EVT-009: the first call with a key runs the tool and keeps its answer
/// in the same transaction as its changes. A repeat with the same request
/// gets that answer again, through today's privacy guard, and changes
/// nothing. A failed call keeps nothing, so it can be tried again with the
/// same key.
fn call_once(db: Connection, ctx: Context, name: String, key: String, arguments: Json) -> ToolOutcome {
  let request = command_keys.request_hash(name, arguments)
  let once =
    glust_sqlite.transaction(db, fn(tx) {
      case command_keys.find(tx, key) {
        Error(message) -> Error(glust_sqlite.SqlError(message))
        Ok(Some(kept)) -> Ok(Repeat(kept))
        Ok(None) -> {
          let outcome = run_tool(tx, ctx, name, arguments)
          case outcome {
            mcp_protocol.ToolText(text, structured) -> {
              let answer = glust_json.to_string(glust_json.Object([
                #("text", glust_json.String(text)),
                #("structured", option.unwrap(structured, glust_json.Null)),
              ]))
              case command_keys.keep(tx, key, command_keys.Kept(name, request, answer), ports.now()) {
                Ok(Nil) -> Ok(First(outcome))
                Error(message) -> Error(glust_sqlite.SqlError(message))
              }
            }
            _ -> Ok(First(outcome))
          }
        }
      }
    })
  case once {
    Ok(First(outcome)) -> outcome
    Ok(Repeat(kept)) if kept.command == name && kept.request_hash == request ->
      repeat_answer(db, name, arguments, kept.answer)
    Ok(Repeat(kept)) -> {
      let first = case kept.command == name {
        True -> "another " <> name <> " call with different arguments"
        False -> "a " <> kept.command <> " call"
      }
      mcp_protocol.BadArguments(
        "idempotency_key " <> key <> " was already used for " <> first <> "; send a new key for a new command",
      )
    }
    // Another connection kept the same key first: its changes stand and
    // ours were rolled back, so answer as a repeat.
    Error(glust_sqlite.SqlError(message)) ->
      case string.contains(message, "UNIQUE"), command_keys.find(db, key) {
        True, Ok(Some(kept)) if kept.command == name && kept.request_hash == request ->
          repeat_answer(db, name, arguments, kept.answer)
        _, _ -> mcp_protocol.ToolFailed("storage: " <> message)
      }
  }
}

fn repeat_answer(db: Connection, name: String, arguments: Json, answer: String) -> ToolOutcome {
  let outcome = case glust_json.parse(answer) {
    Ok(kept) ->
      case glust_json.field(kept, "text"), glust_json.field(kept, "structured") {
        Ok(glust_json.String(text)), Ok(glust_json.Null) -> mcp_protocol.ToolText(text, None)
        Ok(glust_json.String(text)), Ok(structured) -> mcp_protocol.ToolText(text, Some(structured))
        _, _ -> mcp_protocol.ToolFailed("storage: a kept answer is damaged")
      }
    Error(_) -> mcp_protocol.ToolFailed("storage: a kept answer is damaged")
  }
  guard(db, name, arguments, outcome)
}

/// FR-ACT-003: at the manual and advisory levels an AI tool changes
/// nothing. Proposing is checked by the proposal itself (advisory allows
/// it), and a new project belongs to no project's level.
fn level_gate(db: Connection, ctx: Context, name: String, arguments: Json) -> Result(Nil, ToolOutcome) {
  case writes(name) && name != "action_propose", required_string(arguments, "project") {
    True, Ok(project_name) ->
      case service.find_project(db, project_name) {
        Error(_) -> Ok(Nil)
        Ok(project) ->
          case service.may_write(db, project.id, ctx.actor) {
            Ok(Nil) -> Ok(Nil)
            Error(Refused(message)) -> Error(mcp_protocol.ToolFailed(message))
            Error(Usage(message)) -> Error(mcp_protocol.BadArguments(message))
            Error(Storage(message)) -> Error(mcp_protocol.ToolFailed("storage: " <> message))
          }
      }
    _, _ -> Ok(Nil)
  }
}

fn call_allowed(db: Connection, ctx: Context, name: String, arguments: Json) -> ToolOutcome {
  guard(db, name, arguments, dispatch(db, ctx, name, arguments))
}

fn guard(db: Connection, name: String, arguments: Json, outcome: ToolOutcome) -> ToolOutcome {
  case required_string(arguments, "project") {
    Error(_) -> outcome
    Ok(project_name) ->
      case service.find_project(db, project_name) {
        Error(_) -> outcome
        Ok(project) -> guard_private(db, project.id, writes(name), outcome)
      }
  }
}

/// Tools that change something. Their answer is still sent when the result
/// is private, without the private material, because the change was made.
fn writes(name: String) -> Bool {
  list.any(["_create", "_update", "_link", "_set_canon", "_add_item", "_mention", "_import"], fn(end) {
    string.ends_with(name, end)
  })
  || name == "capture_creative_contributions"
  || name == "action_propose"
}

/// FR-AUT-005: leave private material out of an answer unless the author
/// has allowed AI tools to read it.
fn guard_private(db: Connection, project_id: String, wrote: Bool, outcome: ToolOutcome) -> ToolOutcome {
  case outcome {
    mcp_protocol.ToolText(_, Some(value)) ->
      case service.withheld_from_agents(db, project_id) {
        Error(f) -> mcp_protocol.ToolFailed(service.failure_message(f))
        Ok(ids) ->
          case private_guard.scrub(value, ids), wrote {
            private_guard.Kept(_, 0), _ -> outcome
            private_guard.Kept(kept, n), _ ->
              structured(privacy.withheld_note(n) <> "\n\n" <> glust_json.to_string(kept), kept)
            private_guard.Private, True ->
              mcp_protocol.ToolText(
                "Done. The result is private material, so it is not shown: the author has not allowed AI tools to read private material (FR-AUT-005).",
                None,
              )
            private_guard.Private, False ->
              mcp_protocol.ToolFailed(
                "That is private material, and the author has not allowed AI tools to read it (FR-AUT-005).",
              )
          }
      }
    _ -> outcome
  }
}

fn dispatch(db: Connection, ctx: Context, name: String, arguments: Json) -> ToolOutcome {
  case name {
    "project_list" -> project_list(db)
    "action_list" -> action_list(arguments)
    "author_infer" -> with_project(db, arguments, fn(project) { author_infer(db, ctx, project, arguments) })
    "action_propose" ->
      with_project(db, arguments, fn(project) { action_propose(db, ctx, project, arguments) })
    "project_get" -> with_project(db, arguments, fn(project) { project_get(db, project) })
    "project_create" -> project_create(db, ctx, arguments)
    "artifact_create" ->
      with_project(db, arguments, fn(project) { artifact_create(db, ctx, project, arguments) })
    "artifact_get" -> with_project(db, arguments, fn(project) { artifact_get(db, project, arguments) })
    "artifact_search" ->
      with_project(db, arguments, fn(project) { artifact_search(db, project, arguments) })
    "artifact_update" ->
      with_project(db, arguments, fn(project) { artifact_update(db, ctx, project, arguments) })
    "artifact_link" -> with_project(db, arguments, fn(project) { artifact_link(db, ctx, project, arguments) })
    "artifact_get_related" ->
      with_project(db, arguments, fn(project) { artifact_get_related(db, project, arguments) })
    "artifact_get_history" ->
      with_project(db, arguments, fn(project) { artifact_get_history(db, project, arguments) })
    "artifact_set_canon" ->
      with_project(db, arguments, fn(project) { artifact_set_canon(db, ctx, project, arguments) })
    "source_create" -> with_project(db, arguments, fn(project) { source_create(db, ctx, project, arguments) })
    "capture_creative_contributions" ->
      with_project(db, arguments, fn(project) { capture_contributions(db, ctx, project, arguments) })
    "source_get" -> with_project(db, arguments, fn(project) { source_get(db, project, arguments) })
    "conversation_import" ->
      with_project(db, arguments, fn(project) { conversation_import(db, ctx, project, arguments) })
    "composition_create" ->
      with_project(db, arguments, fn(project) { composition_create(db, ctx, project, arguments) })
    "composition_add_item" ->
      with_project(db, arguments, fn(project) { composition_add_item(db, ctx, project, arguments) })
    "composition_get" -> with_project(db, arguments, fn(project) { composition_get(db, project, arguments) })
    "context_build" -> with_project(db, arguments, fn(project) { context_build(db, ctx, project, arguments) })
    "entity_get" -> with_project(db, arguments, fn(project) { entity_get(db, project, arguments) })
    "entity_create" -> with_project(db, arguments, fn(project) { entity_create(db, ctx, project, arguments) })
    "entity_mention" ->
      with_project(db, arguments, fn(project) { entity_mention(db, ctx, project, arguments) })
    "relationship_create" ->
      with_project(db, arguments, fn(project) { relationship_create(db, ctx, project, arguments) })
    "relationship_get" -> with_project(db, arguments, fn(project) { relationship_get(db, project, arguments) })
    "relationship_list" -> with_project(db, arguments, fn(project) { relationship_list(db, project, arguments) })
    "statement_create" ->
      with_project(db, arguments, fn(project) { statement_create(db, ctx, project, arguments) })
    "statement_get" -> with_project(db, arguments, fn(project) { statement_get(db, project, arguments) })
    "statement_search" -> with_project(db, arguments, fn(project) { statement_search(db, project, arguments) })
    "contradictions_list" -> with_project(db, arguments, fn(project) { contradictions_list(db, project, arguments) })
    "world_list" -> with_project(db, arguments, fn(project) { world_list(db, project, arguments) })
    "knowledge_compare" -> with_project(db, arguments, fn(project) { knowledge_compare(db, project, arguments) })
    "meaning_search" -> with_project(db, arguments, fn(project) { meaning_search(db, project, arguments) })
    _ -> mcp_protocol.NoSuchTool
  }
}

// Tools ----------------------------------------------------------------------

fn project_list(db: Connection) -> ToolOutcome {
  use projects <- done(service.list_projects(db))
  let text = case projects {
    [] -> "no projects yet; create one with project_create"
    _ -> string.join(list.map(projects, fn(p) { p.name }), "\n")
  }
  structured(text, glust_json.Object([#("projects", glust_json.Array(list.map(projects, project_json)))]))
}

fn project_get(db: Connection, project: Project) -> ToolOutcome {
  use found <- done(service.list_artifacts(db, project, filter.everything()))
  let count = list.length(found)
  structured(
    project.name <> ": " <> int.to_string(count) <> " artifacts",
    case project_json(project) {
      glust_json.Object(fields) -> glust_json.Object(list.append(fields, [#("artifacts", glust_json.Int(count))]))
      other -> other
    },
  )
}

fn project_create(db: Connection, ctx: Context, arguments: Json) -> ToolOutcome {
  use name <- argument(required_string(arguments, "name"))
  use slug <- argument(optional_string(arguments, "slug"))
  use project <- done(case slug {
    Some(slug) -> service.create_project_as(db, slug, name, ctx)
    None -> service.create_project(db, name, ctx)
  })
  structured("created project " <> project.name, project_json(project))
}

fn artifact_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use input <- argument(new_artifact(arguments))
  use asks <- argument(span_asks(arguments))
  use #(saved, same, spans) <- done(service.capture_with_spans(db, project, input, asks, ctx))
  let saved_json = with_spans_json(artifact_json(saved), spans)
  let note = case same {
    [] -> ""
    _ -> "\nthe same text is already in " <> string.join(same, ", ")
  }
  structured(
    "saved " <> artifact.alias(saved) <> "  " <> saved.title <> note <> spans_note(spans),
    case saved_json {
      glust_json.Object(fields) ->
        glust_json.Object(
          list.append(fields, [#("same_text_in", glust_json.Array(list.map(same, glust_json.String)))]),
        )
      other -> other
    },
  )
}

fn artifact_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find(db, project, reference))
  use spans <- done(service.spans_of(db, found))
  structured(
    artifact.alias(found) <> "  " <> found.title <> "\n\n" <> found.content <> spans_note(spans),
    with_spans_json(artifact_json(found), spans),
  )
}

fn with_spans_json(artifact: Json, spans: List(Span)) -> Json {
  case artifact {
    glust_json.Object(fields) ->
      glust_json.Object(
        list.append(fields, [
          #("source_spans", glust_json.Array(list.map(spans, fn(s) { json_bridge.to_glue(span.snapshot(s)) }))),
        ]),
      )
    other -> other
  }
}

fn spans_note(spans: List(Span)) -> String {
  case spans {
    [] -> ""
    _ -> "\nfrom " <> string.join(list.map(spans, span.describe), "\nfrom ")
  }
}

/// The optional `source_span` of an artifact or batch item.
fn span_asks(arguments: Json) -> Result(List(service.SpanAsk), String) {
  case glust_json.field(arguments, "source_span") {
    Error(Nil) | Ok(glust_json.Null) -> Ok([])
    Ok(glust_json.Object(_) as given) -> {
      use _ <- result.try(span_fields(given))
      use source_ref <- result.try(required_string(given, "source"))
      use message <- result.try(optional_int(given, "message"))
      use start <- result.try(optional_int(given, "start"))
      use end <- result.try(optional_int(given, "end"))
      use quote <- result.try(optional_string(given, "quote"))
      use locator <- result.try(optional_string(given, "locator"))
      Ok([
        service.SpanAsk(
          source_ref,
          span.Request(message: message, start: start, end: end, quote: quote, locator: locator),
        ),
      ])
    }
    Ok(_) -> Error("source_span must be an object")
  }
}

fn span_fields(given: Json) -> Result(Nil, String) {
  let allowed = ["source", "message", "start", "end", "quote", "locator"]
  case given {
    glust_json.Object(fields) ->
      case list.find(fields, fn(field) { !list.contains(allowed, field.0) }) {
        Error(Nil) -> Ok(Nil)
        Ok(#(name, _)) -> Error("source_span: unknown field " <> name <> " (known: " <> string.join(allowed, ", ") <> ")")
      }
    _ -> Error("source_span must be an object")
  }
}

fn source_span_schema() -> Json {
  glust_json.Object([
    #("type", glust_json.String("object")),
    #(
      "description",
      glust_json.String(
        "Where it came from. In an imported conversation: source and message, then start and end (characters counted from 0, end not included) or an exact quote found once in the message; neither means the whole message. The quoted text is always taken from the message. In another source (a book): an optional locator such as \"p. 112\" and quote.",
      ),
    ),
    #(
      "properties",
      glust_json.Object([
        #("source", string_schema("The source's alias, such as SRC-000002.")),
        #("message", integer_schema("The message number, from 1.")),
        #("start", integer_schema("First character, from 0.")),
        #("end", integer_schema("Character after the last one.")),
        #("quote", string_schema("The exact text, as it is in the message.")),
        #("locator", string_schema("For a source with no stored text: where, such as p. 112.")),
      ]),
    ),
    #("required", glust_json.Array([glust_json.String("source")])),
    #("additionalProperties", glust_json.Bool(False)),
  ])
}

fn artifact_search(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use wanted <- argument(search_filter(arguments))
  use query <- argument(optional_string(arguments, "query"))
  case query {
    None -> {
      use found <- done(service.list_artifacts(db, project, wanted))
      structured(
        list_text(list.map(found, line)),
        glust_json.Object([#("artifacts", glust_json.Array(list.map(found, artifact_json)))]),
      )
    }
    Some(words) -> {
      use limit <- argument(optional_int(arguments, "limit"))
      use #(hits, total) <- done(service.search(db, project, words, wanted, option.unwrap(limit, service.default_search_limit)))
      use in_sources <- done(case wanted == filter.everything() {
        True -> service.search_sources(db, project, words)
        False -> Ok([])
      })
      let sources_text = case in_sources {
        [] -> ""
        _ ->
          "\n\nin sources:\n"
          <> string.join(
            list.map(in_sources, fn(hit) { service.source_hit_place(hit) <> "  " <> hit.title <> "\n    " <> hit.snippet }),
            "\n",
          )
      }
      structured(
        list_text(list.map(hits, fn(hit) { line(hit.artifact) <> "\n    " <> hit.snippet }))
          <> service.more_hits_line(list.length(hits), total, "ask with a higher limit to see more")
          <> sources_text,
        glust_json.Object([
          #("total", glust_json.Int(total)),
          #("sources", glust_json.Array(list.map(in_sources, fn(hit) { json_bridge.to_glue(service.source_hit_json(hit)) }))),
          #(
            "artifacts",
            glust_json.Array(
              list.map(hits, fn(hit) {
                case artifact_json(hit.artifact) {
                  glust_json.Object(fields) ->
                    glust_json.Object(list.append(fields, [#("snippet", glust_json.String(hit.snippet))]))
                  other -> other
                }
              }),
            ),
          ),
        ]),
      )
    }
  }
}

fn artifact_update(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use changes <- argument(changes(arguments))
  use current <- done(service.find(db, project, reference))
  use changed <- done(service.update(db, current, changes, ctx))
  structured("updated " <> artifact.alias(changed) <> "  " <> changed.title, artifact_json(changed))
}

fn artifact_link(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use from_reference <- argument(required_string(arguments, "from"))
  use to_reference <- argument(required_string(arguments, "to"))
  use link_type <- argument(result.try(required_string(arguments, "type"), link.parse_type))
  use note <- argument(optional_string(arguments, "note"))
  use epistemic_code <- argument(optional_string(arguments, "epistemic"))
  use epistemic <- argument(kinds.parse_epistemic(option.unwrap(epistemic_code, "unverified")))
  use from <- done(service.find(db, project, from_reference))
  use to <- done(service.find(db, project, to_reference))
  use made <- done(
    service.link(db, from, link_type, to, option.unwrap(note, ""), epistemic, ctx),
  )
  structured(
    "linked " <> artifact.alias(from) <> " " <> link.type_code(link_type) <> " " <> artifact.alias(to),
    with_fields(link_json(made), [
      #("from", glust_json.String(artifact.alias(from))),
      #("to", glust_json.String(artifact.alias(to))),
    ]),
  )
}

fn artifact_get_related(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use type_code <- argument(optional_string(arguments, "type"))
  use only <- argument(case type_code {
    None -> Ok(None)
    Some(code) -> result.map(link.parse_type(code), Some)
  })
  use depth <- argument(optional_int(arguments, "depth"))
  use start <- done(service.find(db, project, reference))
  use links <- done(service.links_of(db, start))
  use reached <- done(service.related(db, project, start, only, option.unwrap(depth, 1)))
  let link_lines =
    list.map(links, fn(l) {
      let other = case l.from_id == start.id {
        True -> l.to_id
        False -> l.from_id
      }
      let other_alias = case service.find(db, project, other) {
        Ok(a) -> artifact.alias(a)
        Error(_) -> other
      }
      let direction = case l.from_id == start.id {
        True -> "out"
        False -> "in"
      }
      #(direction <> " " <> link.type_code(l.link_type) <> " " <> other_alias, l, direction, other_alias)
    })
  let text =
    string.join(
      [
        artifact.alias(start) <> "  " <> start.title,
        "links:",
        list_text(list.map(link_lines, fn(entry) { "  " <> entry.0 })),
        "reachable:",
        list_text(
          list.map(reached, fn(pair) { "  " <> line(pair.0) <> "  (" <> int.to_string(pair.1) <> " away)" }),
        ),
      ],
      "\n",
    )
  structured(
    text,
    glust_json.Object([
      #("artifact", glust_json.String(artifact.alias(start))),
      #(
        "links",
        glust_json.Array(
          list.map(link_lines, fn(entry) {
            with_fields(link_json(entry.1), [
              #("direction", glust_json.String(entry.2)),
              #("other", glust_json.String(entry.3)),
            ])
          }),
        ),
      ),
      #(
        "related",
        glust_json.Array(
          list.map(reached, fn(pair) {
            with_fields(artifact_json(pair.0), [#("distance", glust_json.Int(pair.1))])
          }),
        ),
      ),
    ]),
  )
}

fn artifact_get_history(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find(db, project, reference))
  use revisions <- done(service.history(db, found))
  structured(
    string.join(
      list.map(revisions, fn(r) {
        "revision " <> int.to_string(r.revision) <> "  " <> r.created_at <> "  " <> r.created_by <> "  " <> r.title
      }),
      "\n",
    ),
    glust_json.Object([
      #("artifact", glust_json.String(artifact.alias(found))),
      #(
        "revisions",
        glust_json.Array(
          list.map(revisions, fn(r) {
            glust_json.Object([
              #("revision", glust_json.Int(r.revision)),
              #("title", glust_json.String(r.title)),
              #("content", glust_json.String(r.content)),
              #("content_hash", glust_json.String(r.content_hash)),
              #("created_by", glust_json.String(r.created_by)),
              #("created_at", glust_json.String(r.created_at)),
            ])
          }),
        ),
      ),
    ]),
  )
}

fn artifact_set_canon(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use status <- argument(result.try(required_string(arguments, "status"), kinds.parse_canon))
  use reason <- argument(required_string(arguments, "reason"))
  use current <- done(service.find(db, project, reference))
  use changed <- done(service.change_canon(db, current, status, reason, ctx))
  structured(artifact.alias(changed) <> " is now " <> kinds.canon_code(changed.canon), artifact_json(changed))
}

fn source_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use draft <- argument(source_draft(arguments))
  use made <- done(service.register_source(db, project, draft, ctx))
  structured("registered " <> source.alias(made) <> "  " <> made.title, json_bridge.to_glue(source.snapshot(made)))
}

fn source_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find_source(db, project, reference))
  case found.source_type {
    source.ConversationSource -> {
      use view <- done(service.get_conversation(db, project, reference))
      structured(
        source.alias(found) <> "  " <> found.title <> "\n" <> int.to_string(list.length(view.messages)) <> " messages",
        json_bridge.to_glue(service.source_view_snapshot(view)),
      )
    }
    _ -> structured(source.alias(found) <> "  " <> found.title, json_bridge.to_glue(source.snapshot(found)))
  }
}

fn composition_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use title <- argument(required_string(arguments, "title"))
  use form <- argument(required_string(arguments, "form"))
  use notes <- argument(optional_string(arguments, "notes"))
  use made <- done(service.create_composition(
    db,
    project,
    title,
    form,
    option.unwrap(notes, ""),
    ctx,
  ))
  composition_result(db, project, "created " <> service.composition_line(made), made)
}

fn composition_add_item(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "composition"))
  use artifact_ref <- argument(required_string(arguments, "artifact"))
  use at <- argument(optional_int(arguments, "position"))
  use pin <- argument(optional_int(arguments, "pinned_revision"))
  use note <- argument(optional_string(arguments, "note"))
  let choice = case pin {
    Some(r) -> composition.PinRevision(r)
    None -> composition.FollowLatest
  }
  use changed <- done(service.change_composition(
    db,
    project,
    reference,
    service.AddItem(artifact_ref, choice, option.unwrap(note, ""), at),
    ctx,
  ))
  composition_result(db, project, service.composition_line(changed), changed)
}

fn composition_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(optional_string(arguments, "composition"))
  case reference {
    Some(r) -> {
      use found <- done(service.find_composition(db, project, r))
      composition_result(db, project, service.composition_line(found), found)
    }
    None -> {
      use all <- done(service.list_compositions(db, project))
      structured(
        list_text(list.map(all, service.composition_line)),
        glust_json.Object([
          #("compositions", json_bridge.to_glue(nabokov_json.JArray(list.map(all, composition.snapshot)))),
        ]),
      )
    }
  }
}

fn context_build(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use ask <- argument(context_ask(arguments))
  use _ <- done(service.private_context_allowed(db, project, ask.include_private, ctx))
  use package <- done(service.build_context(db, project, ask))
  structured(context_package.markdown(package), json_bridge.to_glue(context_package.to_json(package)))
}

fn context_ask(arguments: Json) -> Result(service.ContextAsk, String) {
  use objective <- result.try(required_string(arguments, "objective"))
  use artifacts <- result.try(string_list(arguments, "artifacts", fn(r) { Ok(r) }))
  use wanted_tags <- result.try(tags(arguments))
  use wanted_kinds <- result.try(string_list(arguments, "kinds", kinds.parse_kind))
  use depth <- result.try(optional_int(arguments, "depth"))
  use max_tokens <- result.try(optional_int(arguments, "max_context_tokens"))
  use include_private <- result.try(optional_bool(arguments, "include_private"))
  Ok(service.ContextAsk(
    objective: objective,
    artifacts: artifacts,
    tags: wanted_tags,
    kinds: wanted_kinds,
    depth: option.unwrap(depth, 1),
    max_tokens: option.unwrap(max_tokens, context_package.default_max_tokens),
    include_private: option.unwrap(include_private, False),
  ))
}

fn optional_bool(arguments: Json, name: String) -> Result(Option(Bool), String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.Bool(value)) -> Ok(Some(value))
    Ok(glust_json.Null) -> Ok(None)
    Ok(_) -> Error(name <> " must be true or false")
    Error(Nil) -> Ok(None)
  }
}

fn composition_result(db: Connection, project: Project, headline: String, c: composition.Composition) -> ToolOutcome {
  use views <- done(service.view_composition(db, project, c))
  let lines =
    list.map(views, fn(v) {
      int.to_string(v.position)
      <> ". "
      <> v.alias
      <> "  "
      <> v.title
      <> case v.item.pin {
        Some(r) -> "  (pinned to revision " <> int.to_string(r) <> ")"
        None -> ""
      }
    })
  structured(
    string.join([headline, ..lines], "\n"),
    json_bridge.to_glue(service.composition_json(c, views)),
  )
}

fn conversation_import(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use input <- argument(required_string(arguments, "text"))
  use code <- argument(required_string(arguments, "format"))
  use format <- argument(conversation.parse_format(code))
  use title <- argument(optional_string(arguments, "title"))
  use result <- done(service.import_conversation(
    db,
    project,
    input,
    format,
    option.unwrap(title, ""),
    ctx,
  ))
  case result {
    service.AlreadyImported(first) ->
      structured(
        "already imported as " <> source.alias(first) <> "  " <> first.title,
        glust_json.Object([
          #("already_imported", glust_json.Bool(True)),
          #("source", json_bridge.to_glue(source.snapshot(first))),
        ]),
      )
    service.NewConversation(c) ->
      structured(
        "imported "
          <> source.alias(c.source)
          <> "  "
          <> c.source.title
          <> "\n"
          <> int.to_string(list.length(c.messages))
          <> " messages",
        glust_json.Object([
          #("already_imported", glust_json.Bool(False)),
          #("source", json_bridge.to_glue(source.snapshot(c.source))),
          #("external_id", case c.external_id {
            Some(id) -> glust_json.String(id)
            None -> glust_json.Null
          }),
          #("format", glust_json.String(conversation.format_code(c.format))),
          #("content_hash", glust_json.String(c.content_hash)),
          #("messages", glust_json.Int(list.length(c.messages))),
        ]),
      )
  }
}

fn capture_contributions(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use items <- argument(batch_items(arguments))
  use saved <- done(service.capture_batch(db, project, items, ctx))
  let link_count = list.fold(items, 0, fn(total, item) { total + list.length(item.links) })
  structured(
    "saved "
      <> int.to_string(list.length(saved))
      <> " artifacts and "
      <> int.to_string(link_count)
      <> " links\n"
      <> string.join(list.map(saved, line), "\n"),
    glust_json.Object([
      #("aliases", glust_json.Array(list.map(saved, fn(a) { glust_json.String(artifact.alias(a)) }))),
      #("artifacts", glust_json.Array(list.map(saved, artifact_json))),
      #("links", glust_json.Int(link_count)),
    ]),
  )
}

// Arguments ------------------------------------------------------------------

fn batch_items(arguments: Json) -> Result(List(service.BatchItem), String) {
  case glust_json.field(arguments, "items") {
    Ok(glust_json.Array([])) -> Error("the batch is empty")
    Ok(glust_json.Array(items)) -> batch_item_list(items, 1, [])
    Ok(_) -> Error("items must be a list of objects")
    Error(Nil) -> Error("items is required")
  }
}

fn batch_item_list(items: List(Json), index: Int, done: List(service.BatchItem)) -> Result(List(service.BatchItem), String) {
  case items {
    [] -> Ok(list.reverse(done))
    [item, ..rest] ->
      case batch_item(item) {
        Error(message) -> Error("item " <> int.to_string(index) <> ": " <> message)
        Ok(parsed) -> batch_item_list(rest, index + 1, [parsed, ..done])
      }
  }
}

fn batch_item(item: Json) -> Result(service.BatchItem, String) {
  use _ <- result.try(known_fields(item, ["kind", "title", "content", "epistemic", "tags", "dates", "links", "source_span"]))
  use input <- result.try(new_artifact(item))
  use asks <- result.try(span_asks(item))
  use dated <- result.try(string_list(item, "dates", artifact.parse_dated))
  use links <- result.try(case glust_json.field(item, "links") {
    Error(Nil) -> Ok([])
    Ok(glust_json.Null) -> Ok([])
    Ok(glust_json.Array(entries)) -> list.try_map(entries, batch_link)
    Ok(_) -> Error("links must be a list of objects")
  })
  Ok(service.BatchItem(NewArtifact(..input, dates: dated), links, asks))
}

fn batch_link(entry: Json) -> Result(service.BatchLink, String) {
  use _ <- result.try(known_fields(entry, ["type", "to", "note", "epistemic"]))
  use link_type <- result.try(result.try(required_string(entry, "type"), link.parse_type))
  use target <- result.try(required_string(entry, "to"))
  use note <- result.try(optional_string(entry, "note"))
  use epistemic_code <- result.try(optional_string(entry, "epistemic"))
  use epistemic <- result.try(kinds.parse_epistemic(option.unwrap(epistemic_code, "unverified")))
  Ok(service.BatchLink(link_type, target, option.unwrap(note, ""), epistemic))
}

/// Refuse fields this version does not know, so nothing is dropped
/// silently.
fn known_fields(value: Json, allowed: List(String)) -> Result(Nil, String) {
  case value {
    glust_json.Object(fields) ->
      case list.find(fields, fn(field) { !list.contains(allowed, field.0) }) {
        Error(Nil) -> Ok(Nil)
        Ok(#(name, _)) -> Error("unknown field " <> name <> " (known: " <> string.join(allowed, ", ") <> ")")
      }
    _ -> Error("each item must be an object")
  }
}

fn string_list(value: Json, name: String, parse: fn(String) -> Result(a, String)) -> Result(List(a), String) {
  case glust_json.field(value, name) {
    Error(Nil) -> Ok([])
    Ok(glust_json.Null) -> Ok([])
    Ok(glust_json.Array(items)) ->
      list.try_map(items, fn(item) {
        case item {
          glust_json.String(code) -> parse(code)
          _ -> Error(name <> " must be a list of strings")
        }
      })
    Ok(_) -> Error(name <> " must be a list of strings")
  }
}

fn changes(arguments: Json) -> Result(service.Changes, String) {
  use title <- result.try(optional_string(arguments, "title"))
  use content <- result.try(optional_string(arguments, "content"))
  use kind_code <- result.try(optional_string(arguments, "kind"))
  use kind <- result.try(case kind_code {
    None -> Ok(None)
    Some(code) -> result.map(kinds.parse_kind(code), Some)
  })
  use add <- result.try(tag_list(arguments, "add_tags"))
  use remove <- result.try(tag_list(arguments, "remove_tags"))
  Ok(service.Changes(title: title, content: content, kind: kind, add_tags: add, remove_tags: remove))
}

fn source_draft(arguments: Json) -> Result(source.Draft, String) {
  use title <- result.try(required_string(arguments, "title"))
  use type_code <- result.try(required_string(arguments, "type"))
  use source_type <- result.try(source.parse_type(type_code))
  use author <- result.try(optional_string(arguments, "author"))
  use date <- result.try(optional_string(arguments, "date"))
  use url <- result.try(optional_string(arguments, "url"))
  use notes <- result.try(optional_string(arguments, "notes"))
  Ok(source.Draft(
    title: title,
    source_type: source_type,
    author: option.unwrap(author, ""),
    date: option.unwrap(date, ""),
    url: option.unwrap(url, ""),
    notes: option.unwrap(notes, ""),
  ))
}

fn optional_int(arguments: Json, name: String) -> Result(Option(Int), String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.Int(value)) -> Ok(Some(value))
    Ok(glust_json.Null) -> Ok(None)
    Ok(_) -> Error(name <> " must be a whole number")
    Error(Nil) -> Ok(None)
  }
}

fn new_artifact(arguments: Json) -> Result(artifact.NewArtifact, String) {
  use kind_code <- result.try(required_string(arguments, "kind"))
  use kind <- result.try(kinds.parse_kind(kind_code))
  use title <- result.try(required_string(arguments, "title"))
  use content <- result.try(case glust_json.field(arguments, "source_span") {
    // With a source span, a missing text becomes the quoted part.
    Ok(glust_json.Object(_)) -> result.map(optional_string(arguments, "content"), fn(c) { option.unwrap(c, "") })
    _ ->
      case glust_json.field(arguments, "content") {
        Error(Nil) -> Error("content is required, unless source_span gives the text")
        Ok(_) -> required_string(arguments, "content")
      }
  })
  use epistemic_code <- result.try(optional_string(arguments, "epistemic"))
  use epistemic <- result.try(kinds.parse_epistemic(option.unwrap(epistemic_code, "unverified")))
  use tags <- result.try(tags(arguments))
  Ok(NewArtifact(kind, title, content, epistemic, kinds.NotApplicable, tags, [], details.none()))
}

fn search_filter(arguments: Json) -> Result(filter.Filter, String) {
  use kind_code <- result.try(optional_string(arguments, "kind"))
  use kind <- result.try(case kind_code {
    None -> Ok(None)
    Some(code) -> result.map(kinds.parse_kind(code), Some)
  })
  use tags <- result.try(tags(arguments))
  Ok(Filter(..filter.everything(), kind: kind, tags: tags))
}

fn tags(arguments: Json) -> Result(List(artifact.Tag), String) {
  tag_list(arguments, "tags")
}

fn tag_list(arguments: Json, name: String) -> Result(List(artifact.Tag), String) {
  case glust_json.field(arguments, name) {
    Error(Nil) -> Ok([])
    Ok(glust_json.Null) -> Ok([])
    Ok(glust_json.Array(items)) ->
      list.try_map(items, fn(item) {
        case item {
          glust_json.String(code) -> artifact.parse_tag(code)
          _ -> Error("each tag must be a string such as \"theme:memory\"")
        }
      })
    Ok(_) -> Error(name <> " must be a list of strings")
  }
}

fn entity_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(optional_string(arguments, "reference"))
  use query <- argument(optional_string(arguments, "query"))
  use kind <- argument(optional_string(arguments, "kind"))
  case reference, query {
    Some(_), Some(_) -> mcp_protocol.BadArguments("give reference or query, not both")
    Some(r), None -> {
      use found <- done(service.find_entity(db, project, r))
      entities_result(db, project, [#(found, found.name)])
    }
    None, Some(q) -> {
      use found <- done(service.search_entities(db, project, q))
      let kept = case kind {
        Some(k) -> list.filter(found, fn(pair) { entity.kind_code({ pair.0 }.kind) == k })
        None -> found
      }
      entities_result(db, project, kept)
    }
    None, None -> {
      use all <- done(service.list_entities(db, project, option.unwrap(kind, "")))
      entities_result(db, project, list.map(all, fn(e) { #(e, e.name) }))
    }
  }
}

fn entities_result(db: Connection, project: Project, found: List(#(entity.Entity, String))) -> ToolOutcome {
  use views <- done(
    list.try_map(found, fn(pair) {
      case service.entity_view(db, project, pair.0) {
        Ok(view) -> Ok(nabokov_json.JObject([#("entity", view), #("matched", nabokov_json.JString(pair.1))]))
        Error(f) -> Error(f)
      }
    }),
  )
  let text = case found {
    [] -> "no entities"
    _ ->
      string.join(
        list.map(found, fn(pair) {
          case pair.1 == { pair.0 }.name {
            True -> service.entity_line(pair.0)
            False -> service.entity_line(pair.0) <> "  (as " <> pair.1 <> ")"
          }
        }),
        "\n",
      )
  }
  structured(text, glust_json.Object([#("entities", json_bridge.to_glue(nabokov_json.JArray(views)))]))
}

fn entity_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use kind <- argument(required_string(arguments, "kind"))
  use name <- argument(required_string(arguments, "name"))
  use reality <- argument(required_string(arguments, "reality"))
  use aliases <- argument(string_list(arguments, "aliases", fn(v) { Ok(entity.Name(entity.Alias, v)) }))
  use historical <- argument(string_list(arguments, "historical_names", fn(v) { Ok(entity.Name(entity.HistoricalName, v)) }))
  use external <- argument(string_list(arguments, "external_ids", fn(v) { Ok(entity.Name(entity.ExternalId, v)) }))
  use notes <- argument(optional_string(arguments, "notes"))
  use based_on <- argument(optional_string(arguments, "based_on"))
  let ask =
    service.EntityAsk(
      kind: kind,
      name: name,
      reality: reality,
      names: list.flatten([aliases, historical, external]),
      notes: option.unwrap(notes, ""),
      based_on: based_on,
    )
  use made <- done(service.create_entity(db, project, ask, ctx))
  entity_result(db, project, "created " <> service.entity_line(made), made)
}

fn entity_mention(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "entity"))
  use artifact_ref <- argument(required_string(arguments, "artifact"))
  use #(e, a) <- done(service.mention_entity(db, project, reference, artifact_ref, ctx))
  entity_result(db, project, artifact.alias(a) <> " now mentions " <> entity.alias(e) <> " " <> e.name, e)
}

fn entity_result(db: Connection, project: Project, headline: String, e: entity.Entity) -> ToolOutcome {
  use view <- done(service.entity_view(db, project, e))
  structured(headline, glust_json.Object([#("entity", json_bridge.to_glue(view))]))
}

// Relationships and statements (N8.2a) -----------------------------------------

fn text_or_empty(arguments: Json, name: String) -> Result(String, String) {
  optional_string(arguments, name) |> result.map(fn(v) { option.unwrap(v, "") })
}

fn percent_text(arguments: Json) -> Result(String, String) {
  optional_int(arguments, "confidence") |> result.map(fn(v) { option.unwrap(option.map(v, int.to_string), "") })
}

fn relationship_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use subject <- argument(required_string(arguments, "subject"))
  use predicate <- argument(required_string(arguments, "predicate"))
  use object <- argument(required_string(arguments, "object"))
  use mutual <- argument(optional_bool(arguments, "mutual"))
  use world <- argument(text_or_empty(arguments, "world"))
  use status <- argument(text_or_empty(arguments, "status"))
  use from <- argument(text_or_empty(arguments, "valid_from"))
  use to <- argument(text_or_empty(arguments, "valid_to"))
  use context <- argument(text_or_empty(arguments, "context"))
  use evidence <- argument(string_list(arguments, "evidence", Ok))
  use confidence <- argument(percent_text(arguments))
  use supersedes <- argument(text_or_empty(arguments, "supersedes"))
  let ask =
    service.RelationshipAsk(
      subject: subject,
      predicate: predicate,
      object: object,
      direction: case mutual {
        Some(True) -> "mutual"
        _ -> ""
      },
      context: context,
      valid_from: from,
      valid_to: to,
      world: world,
      status: status,
      evidence: evidence,
      confidence: confidence,
      supersedes: supersedes,
    )
  use made <- done(service.record_relationship(db, project, ask, ctx))
  relationship_result(db, project, "recorded", made)
}

fn relationship_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find_relationship(db, project, reference))
  relationship_result(db, project, "", found)
}

fn relationship_result(db: Connection, project: Project, verb: String, r: relationship.Relationship) -> ToolOutcome {
  use view <- done(service.relationship_view(db, project, r))
  use line <- done(service.relationship_line(db, project, r))
  let text = case verb {
    "" -> line
    _ -> verb <> " " <> line
  }
  structured(text, glust_json.Object([#("relationship", json_bridge.to_glue(view))]))
}

fn relationship_list(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use entity_ref <- argument(text_or_empty(arguments, "entity"))
  use world <- argument(text_or_empty(arguments, "world"))
  use at <- argument(text_or_empty(arguments, "at"))
  use all <- argument(optional_bool(arguments, "include_superseded"))
  use possible <- argument(optional_bool(arguments, "with_possible"))
  use found <- done(
    service.list_relationships(
      db,
      project,
      service.RelationshipQuery(entity_ref, world, at, all == Some(True), possible == Some(True)),
    ),
  )
  use views <- done(list.try_map(found, fn(r) { service.relationship_view(db, project, r) }))
  use lines <- done(list.try_map(found, fn(r) { service.relationship_line(db, project, r) }))
  let text = case lines {
    [] -> "no relationships"
    _ -> string.join(lines, "\n")
  }
  structured(text, glust_json.Object([#("relationships", json_bridge.to_glue(nabokov_json.JArray(views)))]))
}

fn statement_create(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use subject <- argument(required_string(arguments, "subject"))
  use predicate <- argument(required_string(arguments, "predicate"))
  use object <- argument(text_or_empty(arguments, "object"))
  use value <- argument(text_or_empty(arguments, "value"))
  use negated <- argument(optional_bool(arguments, "negated"))
  use world <- argument(text_or_empty(arguments, "world"))
  use status <- argument(text_or_empty(arguments, "status"))
  use from <- argument(text_or_empty(arguments, "valid_from"))
  use to <- argument(text_or_empty(arguments, "valid_to"))
  use context <- argument(text_or_empty(arguments, "context"))
  use supports <- argument(string_list(arguments, "supports", Ok))
  use contradicts <- argument(string_list(arguments, "contradicts", Ok))
  use confidence <- argument(percent_text(arguments))
  use supersedes <- argument(text_or_empty(arguments, "supersedes"))
  use basis <- argument(text_or_empty(arguments, "basis"))
  use told_by <- argument(text_or_empty(arguments, "told_by"))
  let ask =
    service.StatementAsk(
      subject: subject,
      predicate: predicate,
      object: object,
      value: value,
      negated: negated == Some(True),
      world: world,
      context: context,
      valid_from: from,
      valid_to: to,
      status: status,
      supports: supports,
      contradicts: contradicts,
      confidence: confidence,
      supersedes: supersedes,
      basis: basis,
      told_by: told_by,
    )
  use made <- done(service.record_statement(db, project, ask, ctx))
  statement_result(db, project, "asserted", made)
}

fn action_list(arguments: Json) -> ToolOutcome {
  use status <- argument(text_or_empty(arguments, "status"))
  use dimension <- argument(text_or_empty(arguments, "dimension"))
  let actions =
    list.filter(act.catalog(), fn(x) {
      { status == "" || act.availability_code(x.availability) == status }
      && { dimension == "" || act.dimension_code(x.dimension) == dimension }
    })
  let lines =
    list.map(actions, fn(x) {
      x.id <> " (" <> act.dimension_code(x.dimension) <> ", " <> act.authorization_code(x.authorization) <> ", "
      <> act.availability_code(x.availability) <> ")"
    })
  let text = case lines {
    [] -> "no actions"
    _ -> string.join(lines, "\n")
  }
  structured(
    text,
    glust_json.Object([#("actions", json_bridge.to_glue(nabokov_json.JArray(list.map(actions, act.to_json))))]),
  )
}

fn author_infer(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use text <- argument(required_string(arguments, "text"))
  use evidence <- argument(string_list(arguments, "evidence", Ok))
  use kind <- argument(text_or_empty(arguments, "kind"))
  use scope <- argument(text_or_empty(arguments, "scope"))
  use differs <- argument(string_list(arguments, "differs_from", Ok))
  let kind = case kind {
    "" -> "preference"
    k -> k
  }
  use made <- done(
    service.infer_preference(db, project, kind, text, scope, evidence, differs, ctx),
  )
  structured(
    "inferred " <> service.inference_line(made) <> " (not confirmed; the author decides)",
    glust_json.Object([#("inference", json_bridge.to_glue(inference.snapshot(made)))]),
  )
}

fn action_propose(db: Connection, ctx: Context, project: Project, arguments: Json) -> ToolOutcome {
  use action <- argument(required_string(arguments, "action"))
  use targets <- argument(string_list(arguments, "targets", Ok))
  use motivation <- argument(required_string(arguments, "motivation"))
  use observations <- argument(string_list(arguments, "observations", Ok))
  use benefit <- argument(text_or_empty(arguments, "benefit"))
  use cost <- argument(text_or_empty(arguments, "cost"))
  use risks <- argument(string_list(arguments, "risks", Ok))
  let draft =
    proposal.Draft(
      action: action,
      targets: targets,
      motivation: motivation,
      observations: observations,
      benefit: benefit,
      cost: cost,
      risks: risks,
    )
  use made <- done(service.propose_action(db, project, draft, ctx))
  structured(
    "proposed " <> service.proposal_line(db, project, made),
    glust_json.Object([#("proposal", json_bridge.to_glue(service.proposal_json(db, project, made)))]),
  )
}

fn statement_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find_statement(db, project, reference))
  statement_result(db, project, "", found)
}

fn statement_result(db: Connection, project: Project, verb: String, st: statement.Statement) -> ToolOutcome {
  use view <- done(service.statement_view(db, project, st))
  use line <- done(service.statement_line(db, project, st))
  let text = case verb {
    "" -> line
    _ -> verb <> " " <> line
  }
  structured(text, glust_json.Object([#("statement", json_bridge.to_glue(view))]))
}

fn statement_search(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use query <- argument(text_or_empty(arguments, "query"))
  use entity_ref <- argument(text_or_empty(arguments, "entity"))
  use world <- argument(text_or_empty(arguments, "world"))
  use at <- argument(text_or_empty(arguments, "at"))
  use all <- argument(optional_bool(arguments, "include_superseded"))
  use possible <- argument(optional_bool(arguments, "with_possible"))
  use found <- done(
    service.list_statements(
      db,
      project,
      service.StatementQuery(entity_ref, world, at, query, all == Some(True), possible == Some(True)),
    ),
  )
  use views <- done(list.try_map(found, fn(st) { service.statement_view(db, project, st) }))
  use lines <- done(list.try_map(found, fn(st) { service.statement_line(db, project, st) }))
  let text = case lines {
    [] -> "no statements"
    _ -> string.join(lines, "\n")
  }
  structured(text, glust_json.Object([#("statements", json_bridge.to_glue(nabokov_json.JArray(views)))]))
}

fn world_list(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use entity_ref <- argument(text_or_empty(arguments, "entity"))
  use found <- done(service.world_counts(db, project, entity_ref))
  let text = case found {
    [] -> "no relationships or statements yet"
    _ -> string.join(list.map(found, service.world_count_line), "\n")
  }
  structured(
    text,
    glust_json.Object([#("worlds", json_bridge.to_glue(nabokov_json.JArray(list.map(found, service.world_count_json))))]),
  )
}

fn knowledge_compare(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use holder <- argument(required_string(arguments, "holder"))
  use #(h, findings) <- done(service.compare_knowledge(db, project, holder))
  use view <- done(service.knowledge_json(db, project, h, findings))
  let name = service.holder_name(h)
  let text = case findings {
    [] -> name <> ": nothing to compare yet"
    _ -> string.join(list.map(findings, fn(f) { knowledge.describe(f, name) }), "\n")
  }
  structured(text, glust_json.Object([#("knowledge", json_bridge.to_glue(view))]))
}

fn meaning_search(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use query <- argument(required_string(arguments, "query"))
  use model <- argument(text_or_empty(arguments, "model"))
  use limit <- argument(optional_int(arguments, "limit"))
  use withheld <- done(service.withheld_from_agents(db, project.id))
  use found <- done(service.search_meaning(
    db,
    project,
    query,
    model,
    option.unwrap(limit, semantic.default_limit),
    withheld,
  ))
  let lines =
    list.map(found.hits, fn(h) { semantic.score_text(h.score) <> "  " <> line(h.artifact) })
  let left_out = case found.stale + found.missing {
    0 -> ""
    _ ->
      "\n\nleft out: "
      <> int.to_string(found.stale)
      <> " changed since they were indexed, "
      <> int.to_string(found.missing)
      <> " not indexed"
  }
  structured(
    "by meaning with " <> found.model <> ":\n" <> list_text(lines) <> left_out,
    glust_json.Object([#("meaning", json_bridge.to_glue(service.meaning_found_json(found)))]),
  )
}

fn contradictions_list(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use entity_ref <- argument(text_or_empty(arguments, "entity"))
  use world <- argument(text_or_empty(arguments, "world"))
  use possible <- argument(optional_bool(arguments, "with_possible"))
  use found <- done(service.contradictions(db, project, entity_ref, world, possible == Some(True)))
  use views <- done(list.try_map(found, fn(c) { service.contradiction_json(db, project, c) }))
  let text = case found {
    [] -> "no contradictions found"
    _ -> string.join(list.map(found, contradiction.describe), "\n")
  }
  structured(text, glust_json.Object([#("contradictions", json_bridge.to_glue(nabokov_json.JArray(views)))]))
}

fn required_string(arguments: Json, name: String) -> Result(String, String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.String(value)) -> Ok(value)
    Ok(_) -> Error(name <> " must be a string")
    Error(Nil) -> Error(name <> " is required")
  }
}

fn optional_string(arguments: Json, name: String) -> Result(Option(String), String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.String(value)) -> Ok(Some(value))
    Ok(glust_json.Null) -> Ok(None)
    Ok(_) -> Error(name <> " must be a string")
    Error(Nil) -> Ok(None)
  }
}

/// MCP clients name themselves in `initialize`; each change they make is
/// recorded as that agent (FR-MCP-008).
fn actor(session: Session) -> kinds.Actor {
  kinds.Agent(option.unwrap(session.client_name, "mcp-client"))
}

// Results --------------------------------------------------------------------

fn with_project(db: Connection, arguments: Json, body: fn(Project) -> ToolOutcome) -> ToolOutcome {
  use name <- argument(required_string(arguments, "project"))
  use project <- done(service.find_project(db, name))
  body(project)
}

/// Bad arguments are a protocol error the client sees as such (-32602).
fn argument(parsed: Result(a, String), body: fn(a) -> ToolOutcome) -> ToolOutcome {
  case parsed {
    Ok(value) -> body(value)
    Error(message) -> mcp_protocol.BadArguments(message)
  }
}

/// A refusal or a storage failure is a tool result with `isError`, so the
/// model reads the message and can try again; a usage failure is a bad
/// argument.
fn done(outcome: Result(a, Failure), body: fn(a) -> ToolOutcome) -> ToolOutcome {
  case outcome {
    Ok(value) -> body(value)
    Error(Usage(message)) -> mcp_protocol.BadArguments(message)
    Error(Refused(message)) -> mcp_protocol.ToolFailed(message)
    Error(Storage(message)) -> mcp_protocol.ToolFailed("storage: " <> message)
  }
}

fn structured(text: String, value: Json) -> ToolOutcome {
  mcp_protocol.ToolText(text, Some(value))
}

fn project_json(p: Project) -> Json {
  glust_json.Object([
    #("id", glust_json.String(p.id)),
    #("slug", glust_json.String(p.slug)),
    #("name", glust_json.String(p.name)),
    #("created_at", glust_json.String(p.created_at)),
  ])
}

fn artifact_json(a: Artifact) -> Json {
  json_bridge.to_glue(artifact.snapshot(a))
}

fn link_json(l: Link) -> Json {
  json_bridge.to_glue(link.snapshot(l))
}

fn with_fields(value: Json, extra: List(#(String, Json))) -> Json {
  case value {
    glust_json.Object(fields) -> glust_json.Object(list.append(fields, extra))
    other -> other
  }
}

fn line(a: Artifact) -> String {
  artifact.alias(a) <> "  " <> a.title <> "  [" <> kinds.kind_code(a.kind) <> "]"
}

fn list_text(lines: List(String)) -> String {
  case lines {
    [] -> "no artifacts"
    _ -> string.join(lines, "\n")
  }
}

// Schemas --------------------------------------------------------------------

/// A tool that changes something says it takes `idempotency_key`
/// (FR-EVT-009).
fn with_idempotency_key(tool: mcp_protocol.ToolSpec) -> mcp_protocol.ToolSpec {
  case writes(tool.name), tool.input_schema {
    True, glust_json.Object(fields) -> {
      let key =
        string_schema(
          "A key you choose for this call, up to 200 characters. Sending the same call again with the same key returns the first answer and changes nothing.",
        )
      let fields =
        list.map(fields, fn(f) {
          case f {
            #("properties", glust_json.Object(properties)) ->
              #("properties", glust_json.Object(list.append(properties, [#("idempotency_key", key)])))
            other -> other
          }
        })
      ToolSpec(..tool, input_schema: glust_json.Object(fields))
    }
    _, _ -> tool
  }
}

fn object_schema(properties: List(#(String, Json)), required: List(String)) -> Json {
  glust_json.Object([
    #("type", glust_json.String("object")),
    #("properties", glust_json.Object(properties)),
    #("required", glust_json.Array(list.map(required, glust_json.String))),
    #("additionalProperties", glust_json.Bool(False)),
  ])
}

fn string_schema(description: String) -> Json {
  glust_json.Object([#("type", glust_json.String("string")), #("description", glust_json.String(description))])
}

fn enum_schema(description: String, values: List(String)) -> Json {
  glust_json.Object([
    #("type", glust_json.String("string")),
    #("description", glust_json.String(description)),
    #("enum", glust_json.Array(list.map(values, glust_json.String))),
  ])
}

fn epistemic_codes() -> List(String) {
  [
    "unverified", "hypothetical", "supported", "contested", "contradicted", "author_confirmed",
    "fictionally_established",
  ]
}

fn integer_schema(description: String) -> Json {
  glust_json.Object([#("type", glust_json.String("integer")), #("description", glust_json.String(description))])
}

fn string_array_schema(description: String) -> Json {
  glust_json.Object([
    #("type", glust_json.String("array")),
    #("description", glust_json.String(description)),
    #("items", glust_json.Object([#("type", glust_json.String("string"))])),
  ])
}

fn boolean_schema(description: String) -> Json {
  glust_json.Object([#("type", glust_json.String("boolean")), #("description", glust_json.String(description))])
}

fn tags_schema() -> Json {
  glust_json.Object([
    #("type", glust_json.String("array")),
    #("description", glust_json.String("Tags as dimension:value, such as theme:memory or character:vera.")),
    #("items", glust_json.Object([#("type", glust_json.String("string"))])),
  ])
}
