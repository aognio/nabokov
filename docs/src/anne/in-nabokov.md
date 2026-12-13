# ANNE in Nabokov

Status: describes what is built on 2026-12-11. The principles themselves are
in [ANNE principles](principles.md), which does not depend on Nabokov.

| Principle | What Nabokov does today |
|---|---|
| P002 Atomization | Each idea, note, fragment or draft is its own artifact; a conversation is imported as a source and artifacts point back to the messages they came from. |
| P003 Persistent identity | Every artifact has a UUID and a readable alias such as `IDE-000001`; reclassifying it keeps its number. |
| P004 Genetic traceability | Revisions record who made them; 13 link types (`derived_from`, `inspired_by` and so on); source spans tie an artifact to a passage. |
| P005 Emergent organization | Free `dimension:value` tags and links; no fixed taxonomy. |
| P012 Graduated autonomy | Partly: four levels per project and scoped, revocable policies; running actions under a policy comes with N10.4. See [Agent autonomy](../design/autonomy.md). |
| P015 Sovereignty over canon | Agents can propose canon but not approve, reject or supersede; refusals are logged. |
| P017 Evidence and speculation | Every artifact and link has an epistemic status; agents cannot mark anything `author_confirmed`. |
| P018 Rejected alternatives | Rejected and superseded artifacts are kept; context packages leave them out unless asked. |
| P019 Provider independence | Nabokov calls no AI provider; any MCP client can use it. |
| P022 Uncertainty | Dates can be partial, approximate or ranges (`2017-11`, `~1999`, `between 2016 and 2018`, `before 1920`); epistemic statuses include `contested` and `hypothetical`. |
| P023 Reversible operations | Every change is an event; revisions are never overwritten; `revise --restore` brings back an earlier one. |
| P024 Chronology and presentation | Historical and fictional dates are kept on artifacts; compositions keep their own order. |
| P025 Reuse across compositions | A composition holds references, pinned to a revision or following the latest; one artifact can be in many. |

The others (P001, P006 to P011, P013, P014, P016, P020, P021) wait on later
milestones: the world and author models (M4), the act model (M5) and agentic
features (M6).
