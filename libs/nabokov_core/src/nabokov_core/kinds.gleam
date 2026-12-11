//// Closed vocabularies of the ANNE domain. Each type has a stable text code
//// (stored in SQLite and event payloads) and a parser for CLI input.

import gleam/list

pub type ArtifactKind {
  Idea
  Observation
  ResearchNote
  AutobiographicalMemory
  HistoricalHypothesis
  NarrativeHypothesis
  DialogueFragment
  SceneDraft
  CharacterInsight
  PhilosophicalConcept
  CreativeConstraint
  AuthorialDecision
  UnresolvedQuestion
  MethodologicalPrinciple
}

pub fn all_kinds() -> List(ArtifactKind) {
  [
    Idea, Observation, ResearchNote, AutobiographicalMemory,
    HistoricalHypothesis, NarrativeHypothesis, DialogueFragment, SceneDraft,
    CharacterInsight, PhilosophicalConcept, CreativeConstraint,
    AuthorialDecision, UnresolvedQuestion, MethodologicalPrinciple,
  ]
}

pub fn kind_code(kind: ArtifactKind) -> String {
  case kind {
    Idea -> "idea"
    Observation -> "observation"
    ResearchNote -> "research_note"
    AutobiographicalMemory -> "autobiographical_memory"
    HistoricalHypothesis -> "historical_hypothesis"
    NarrativeHypothesis -> "narrative_hypothesis"
    DialogueFragment -> "dialogue_fragment"
    SceneDraft -> "scene_draft"
    CharacterInsight -> "character_insight"
    PhilosophicalConcept -> "philosophical_concept"
    CreativeConstraint -> "creative_constraint"
    AuthorialDecision -> "authorial_decision"
    UnresolvedQuestion -> "unresolved_question"
    MethodologicalPrinciple -> "methodological_principle"
  }
}

/// Three-letter prefix shown before the human number, e.g. SCN-000018.
/// The prefix follows the current kind; the number never changes.
pub fn kind_prefix(kind: ArtifactKind) -> String {
  case kind {
    Idea -> "IDE"
    Observation -> "OBS"
    ResearchNote -> "NOT"
    AutobiographicalMemory -> "MEM"
    HistoricalHypothesis -> "HYP"
    NarrativeHypothesis -> "HYP"
    DialogueFragment -> "DLG"
    SceneDraft -> "SCN"
    CharacterInsight -> "CHR"
    PhilosophicalConcept -> "CON"
    CreativeConstraint -> "CST"
    AuthorialDecision -> "DEC"
    UnresolvedQuestion -> "QST"
    MethodologicalPrinciple -> "PRN"
  }
}

pub fn parse_kind(code: String) -> Result(ArtifactKind, String) {
  case list.find(all_kinds(), fn(k) { kind_code(k) == code }) {
    Ok(kind) -> Ok(kind)
    Error(_) -> Error("unknown artifact kind: " <> code)
  }
}

pub fn is_known_prefix(prefix: String) -> Bool {
  list.contains(all_prefixes(), prefix)
}

/// The kind codes used in aliases, each once, in kind order (HYP serves two kinds).
pub fn all_prefixes() -> List(String) {
  list.unique(list.map(all_kinds(), kind_prefix))
}

pub type EpistemicStatus {
  Unverified
  Hypothetical
  Supported
  Contested
  Contradicted
  AuthorConfirmed
  FictionallyEstablished
}

pub fn epistemic_code(status: EpistemicStatus) -> String {
  case status {
    Unverified -> "unverified"
    Hypothetical -> "hypothetical"
    Supported -> "supported"
    Contested -> "contested"
    Contradicted -> "contradicted"
    AuthorConfirmed -> "author_confirmed"
    FictionallyEstablished -> "fictionally_established"
  }
}

pub fn parse_epistemic(code: String) -> Result(EpistemicStatus, String) {
  let all = [
    Unverified, Hypothetical, Supported, Contested, Contradicted,
    AuthorConfirmed, FictionallyEstablished,
  ]
  case list.find(all, fn(s) { epistemic_code(s) == code }) {
    Ok(status) -> Ok(status)
    Error(_) -> Error("unknown epistemic status: " <> code)
  }
}

pub type CanonStatus {
  NotApplicable
  Exploratory
  Candidate
  Approved
  Superseded
  Rejected
}

pub fn canon_code(status: CanonStatus) -> String {
  case status {
    NotApplicable -> "not_applicable"
    Exploratory -> "exploratory"
    Candidate -> "candidate"
    Approved -> "approved"
    Superseded -> "superseded"
    Rejected -> "rejected"
  }
}

pub fn all_canon() -> List(CanonStatus) {
  [NotApplicable, Exploratory, Candidate, Approved, Superseded, Rejected]
}

pub fn parse_canon(code: String) -> Result(CanonStatus, String) {
  case list.find(all_canon(), fn(s) { canon_code(s) == code }) {
    Ok(status) -> Ok(status)
    Error(_) -> Error("unknown canon status: " <> code)
  }
}

pub type AutonomyLevel {
  ManualOnly
  SuggestOnly
  ApprovalRequired
  AutomaticallyAllowed
}

pub fn autonomy_code(level: AutonomyLevel) -> String {
  case level {
    ManualOnly -> "manual_only"
    SuggestOnly -> "suggest_only"
    ApprovalRequired -> "approval_required"
    AutomaticallyAllowed -> "automatically_allowed"
  }
}

/// Who performed an operation. ANNE-P015: only the author decides canon.
pub type Actor {
  Author
  Agent(name: String)
  System
}

pub fn actor_code(actor: Actor) -> String {
  case actor {
    Author -> "author"
    Agent(name) -> "agent:" <> name
    System -> "system"
  }
}

/// The inverse of `actor_code`: `agent:researcher` is `Agent("researcher")`.
/// A bare name is an agent too.
pub fn parse_actor(code: String) -> Actor {
  case code {
    "author" -> Author
    "system" -> System
    "agent:" <> name -> Agent(name)
    _ -> Agent(code)
  }
}
