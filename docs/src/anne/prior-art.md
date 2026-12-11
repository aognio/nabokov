# Prior-art register

Status: first pass, 2026-12-11 (task N6.6, spec §5.8). Each entry was checked
against the source linked under it on that date. Where a source did not
confirm a detail, the entry says so instead of filling it in. Product
features are described only as far as the checked page describes them.

This register does not claim that Nabokov is the first system of its kind.
Every idea below came first somewhere else.

**Licensing, for all entries.** Nabokov takes ideas from these systems, not
code, text, file formats or assets. Nothing below is copied into the
repository. The license line in each entry says what the checked source
states, nothing more; it is not legal advice.

## Literary practice

### Nabokov's index cards

- **Source:** Vladimir Nabokov, interviewed by Herbert Gold, "The Art of
  Fiction No. 40", *The Paris Review* 41 (Summer–Fall 1967).
  *The Original of Laura*, ed. Dmitri Nabokov (Knopf and Penguin,
  17 November 2009), reproduces 138 cards.
- **Contribution:** A novel written as separate cards and arranged later.
  In his words: "The pattern of the thing precedes the thing. I fill in the
  gaps of the crossword at any spot I happen to choose. These bits I write
  on index cards until the novel is done."
- **Techniques:** One fragment per card; cards written in any order; cards
  also hold word choices, memos and afterthoughts; order decided late.
- **For ANNE:** The root of P001 (nonlinear composition), P002
  (atomization) and P024 (chronology apart from presentation order).
- **In Nabokov:** Artifacts are the cards; compositions are the arrangement,
  and one artifact can sit in many arrangements without being copied (P025).
- **Limits:** Paper has no links, history or search; the method depends on
  one author's memory of the whole.
- **Checked:** <https://www.theparisreview.org/interviews/4310/the-art-of-fiction-no-40-vladimir-nabokov>,
  <https://en.wikipedia.org/wiki/The_Original_of_Laura>

## Writing tools

### Scrivener

- **Source:** Literature & Latte; original author Keith Blount. First release
  20 January 2007.
- **Contribution:** A long-form writing tool where a manuscript is many small
  documents that can be rearranged.
- **Techniques (as the checked page lists them):** corkboard of virtual index
  cards rearranged by drag and drop; outliner; snapshots before big changes;
  export to EPUB, HTML, MultiMarkdown and other formats.
- **For ANNE:** P001 and P023 (snapshots as a reversible step).
- **In Nabokov:** Revisions are kept for every change, which covers what
  snapshots do; compositions export to Markdown. A card or outline view is
  not built.
- **Limits:** Documents belong to one project's tree; there are no typed links
  between fragments and no record of where a fragment came from.
- **License:** proprietary.
- **Checked:** <https://en.wikipedia.org/wiki/Scrivener_(software)>

### Aeon Timeline

- **Source:** Australian company; founder Matt Tobin. First released 2012.
- **Contribution:** A timeline tool for writers and projects.
- **Techniques (as the checked pages list them):** events tied to entities of
  set types (person, place, object, organization and others); an entity's
  role in an event (observer, participant, start, end); sync with Scrivener
  on Mac (as of 2013).
- **For ANNE:** P024 (story time kept apart from telling order) and P008
  (world model).
- **In Nabokov:** Artifacts already carry fictional and historical dates with
  bounds; a timeline view and entities with roles belong to the world model
  (M4).
- **Limits:** Not checked beyond the pages listed.
- **License:** commercial; terms not checked.
- **Checked:** <https://www.aeontimeline.com/about-us>,
  <https://www.outlinersoftware.com/topics/viewt/5143>

### Novelcrafter

- **Source:** Started in 2023 by Leonie as a one-person project; now a small
  remote company.
- **Contribution:** A novel-writing tool with a "Codex": a story bible that
  also feeds the AI's context.
- **Techniques:** Codex entries by category with details, tags and references
  to other entries, shareable across books; names and aliases recognized as
  you type; every mention indexed; "progressions" tie a detail to a point in
  the timeline; AI writing uses the Codex as context. Its own FAQ advises
  giving the AI only what each request needs.
- **For ANNE:** P008, P010 (identities that change over time) and P019.
- **In Nabokov:** The context builder already picks material by fixed rules
  within a token budget and lists what it left out. Aliases, mentions and
  progressions belong to the world model (M4).
- **Limits:** A hosted service; how it records where an idea came from, or
  who confirmed it, was not checked.
- **License:** proprietary service.
- **Checked:** <https://www.novelcrafter.com/features/codex>,
  <https://novelcrafter.com/about-us>

## Hypertext and notes

### NoteCards (Xerox PARC)

- **Source:** Frank Halasz, Thomas Moran and Randall Trigg, built at Xerox
  PARC from 1984. Halasz, Moran and Trigg, "NoteCards in a Nutshell",
  *ACM SIGCHI Bulletin* 17(SI), 45–52, 1987,
  doi:10.1145/30851.30859.
- **Contribution:** An environment for authoring and working with ideas as a
  network of cards.
- **Techniques:** cards with text or graphics; typed links between cards;
  browsers that draw the network; fileboxes to group cards; new card types
  written in Lisp.
- **For ANNE:** P002, P004 (traceability through links) and P005.
- **In Nabokov:** Typed links (13 types, each with its own epistemic status)
  are the same idea, with history kept when a link is removed.
- **Limits:** Fixed-size cards; no history of changes.
- **License:** sold commercially by Venue later; current license not checked.
- **Checked:** <https://en.wikipedia.org/wiki/NoteCards>,
  <https://interlisp.org/history/bibliography/yeqk68gn/>

### Storyspace

- **Source:** Jay David Bolter, John B. Smith and Michael Joyce. Shown in
  October 1987 at the first Hypertext conference, Chapel Hill. Eastgate
  Systems has published it since 1990.
- **Contribution:** A tool for writing and reading hypertext fiction, with a
  visual map of how the parts connect. Used for *afternoon, a story*
  (Joyce), *Victory Garden* (Moulthrop) and *Patchwork Girl* (Jackson).
- **For ANNE:** P001 and P024: the reader's path differs from the order of
  writing.
- **In Nabokov:** Compositions give several orders over the same artifacts;
  reader paths are out of scope.
- **Limits:** Built for hypertext as the final form, not for preparing a
  linear novel.
- **License:** proprietary.
- **Checked:** <https://en.wikipedia.org/wiki/Storyspace>

### Tinderbox

- **Source:** Eastgate Systems; Mark Bernstein. First released 2002.
- **Contribution:** A tool for notes, plans and ideas, close to spatial
  hypertext and mind maps.
- **Techniques (as the checked page lists them):** notes in maps; "agents",
  which are saved searches that keep running.
- **For ANNE:** P005 (organization that emerges) and P013 (associative
  discovery).
- **In Nabokov:** Tags have no fixed list, so groups can emerge; saved
  searches are not built.
- **Limits:** Not checked beyond the page listed.
- **License:** proprietary.
- **Checked:** <https://en.wikipedia.org/wiki/Tinderbox_(application_software)>

### Obsidian

- **Source:** Shida Li and Erica Xu (Dynalist Inc.). First beta 30 March
  2020; version 1.0 on 13 October 2022.
- **Contribution:** Notes kept as plain Markdown files in a local folder.
- **Techniques:** links between notes; a graph view; core and community
  plugins, including database-style views and a free-form canvas.
- **For ANNE:** P019 (memory that does not depend on one provider): the
  author keeps the files.
- **In Nabokov:** Data lives in one local SQLite file, and the project export
  writes JSON Lines and Markdown files that can be read without Nabokov.
- **Limits:** A file is the unit, so fragments, status and history live in
  conventions, not in the model.
- **License:** proprietary, free for personal and commercial use.
- **Checked:** <https://en.wikipedia.org/wiki/Obsidian_(software)>

## Qualitative research

### ATLAS.ti

- **Source:** Prototype by Thomas Muhr in the ATLAS project at TU Berlin,
  1989–1992; first commercial version 1993.
- **Contribution:** Software for qualitative data analysis: finding, tagging
  and annotating parts of unstructured material.
- **For ANNE:** P004 and P017: a claim keeps its tie to the passage it came
  from.
- **In Nabokov:** Source spans tie an artifact to an exact range of
  characters in a conversation message, or to a page and quote in a source.
- **Limits:** Built for analysis of data, not for writing.
- **License:** proprietary.
- **Checked:** <https://en.wikipedia.org/wiki/ATLAS.ti>,
  <https://atlasti.com/about-atlas-ti>

### MAXQDA

- **Source:** VERBI GmbH, Berlin. Its predecessor MAX ran on DOS in 1989;
  MAXQDA dates from 1995.
- **Contribution:** Qualitative and mixed-methods analysis.
- **Techniques:** a code system for marking and finding passages; memos as a
  core part of the work; codes tied to numeric attributes; agreement checks
  between coders.
- **For ANNE:** P005 and P021 (the reasoning stays visible as memos).
- **In Nabokov:** Tags with dimensions play the part of codes; research notes
  play the part of memos.
- **Limits:** As for ATLAS.ti.
- **License:** proprietary; a free reader exists.
- **Checked:** <https://en.wikipedia.org/wiki/MAXQDA>

## Creativity support and ontologies

### combinFormation

- **Source:** Andruid Kerne, Eunyee Koh, Steven M. Smith, Andrew Webb and
  Blake Dworaczyk, "combinFormation: Mixed-Initiative Composition of Image
  and Text Surrogates Promotes Information Discovery", *ACM Transactions on
  Information Systems* 27(1), article 5, December 2008.
- **Contribution:** A creativity support tool where a software agent and the
  user build one visual composition of clippings together.
- **Techniques:** clippings that link back to their source; the agent crawls
  and adds clippings over time; the user moves, removes and rates them, and
  ratings steer the agent; a pause control and a "cool space" the agent
  does not touch; older items fade.
- **For ANNE:** P011 (mixed initiative), P012 (autonomy the author can limit
  or take back) and P013.
- **In Nabokov:** Agents can propose but not approve canon or mark their own
  claims as author-confirmed; an agent-free area like the "cool space" is
  not built.
- **Limits:** A study of design students gathering prior work (182
  students), not of novelists.
- **Checked:** <https://ecologylab.net/research/publications/combinFormationTOIS2008.pdf>

### Palantir Foundry Ontology

- **Source:** Palantir's product documentation (current pages; no single
  publication date).
- **Contribution:** An operational layer over an organization's data:
  "semantic" parts (objects, properties, links) and "kinetic" parts
  (actions, functions, security). Users change objects only through
  defined action types; roles control who can use which object, link and
  action type.
- **For ANNE:** P016 (knowledge kept apart from action) and P008.
- **In Nabokov:** Every change is a named domain event with an actor, and
  the MCP tools are the only way an agent changes anything. The act model
  (M5) is where action types with their own checks would go.
- **Limits:** Built for organizations and large data, not for one author.
- **License:** proprietary platform.
- **Checked:** <https://palantir.com/docs/foundry/ontology/overview/>,
  <https://palantir.com/docs/foundry/ontology/core-concepts/>

## Research on narrative memory and writing agents

A small first sample, not a survey.

### Generative Agents

- **Source:** Joon Sung Park, Joseph C. O'Brien, Carrie J. Cai, Meredith
  Ringel Morris, Percy Liang and Michael S. Bernstein, "Generative Agents:
  Interactive Simulacra of Human Behavior", UIST '23; arXiv:2304.03442
  (April 2023).
- **Contribution:** Agents that keep a "memory stream" of experiences in
  natural language, retrieve from it, reflect and plan.
- **Techniques:** each memory scored by recency, importance (rated by the
  model) and relevance (embedding similarity), summed; reflections made when
  recent importance passes a threshold, stored with pointers to the
  memories behind them.
- **For ANNE:** P021: a derived insight points to its evidence.
- **In Nabokov:** Links of type `derived_from` and source spans do this for
  the author's material. Nabokov's context builder ranks by fixed rules
  instead of a model's scores, so the same request gives the same package.
- **Limits:** Simulated characters, not a writing workflow; importance
  scores come from the model and cannot be checked.
- **Checked:** <https://arxiv.org/abs/2304.03442>,
  <https://ar5iv.labs.arxiv.org/html/2304.03442>

### Re3

- **Source:** Kevin Yang, Yuandong Tian, Nanyun Peng and Dan Klein, "Re3:
  Generating Longer Stories With Recursive Reprompting and Revision",
  EMNLP 2022, pp. 4393–4479, doi:10.18653/v1/2022.emnlp-main.296.
- **Contribution:** Generating long stories by planning first, then writing
  and revising against the plan.
- **For ANNE:** P020 (progressive consolidation).
- **In Nabokov:** Not a goal: Nabokov does not generate the novel. The idea of
  checking new text against a plan fits the world model (M4).
- **Limits:** Only the citation was checked, not the method.
- **Checked:** <https://aclanthology.org/2022.emnlp-main.296>

### Dramatron

- **Source:** Piotr Mirowski, Kory W. Mathewson, Jaylen Pittman and Richard
  Evans, "Co-Writing Screenplays and Theatre Scripts with Language Models:
  An Evaluation by Industry Professionals", arXiv:2209.14958 (September
  2022). DeepMind's page names an ACM CHI venue with an unclear year; the
  venue is not confirmed here.
- **Contribution:** Top-down co-writing: from a one-line premise to title and
  characters, plot outline, locations and then dialogue, each step editable.
- **Findings:** 15 theatre and film professionals found the structure useful
  for inspiration and world-building, but reported clichéd dialogue, bias,
  weak motivation and scenes that did not match each other; over half felt
  little ownership of the output.
- **For ANNE:** P015 (authorial sovereignty) and P011: the ownership finding
  argues for keeping the author the decider.
- **In Nabokov:** Canon decisions are the author's alone, and every artifact
  records whether a person or an agent made it.
- **Checked:** <https://arxiv.org/abs/2209.14958>,
  <https://deepmind.google/research/publications/13609/>

### Proactive thought partners for writing

- **Source:** Chao Zhang, Abe Davis, Chih-Wei Chen and Chin-Chia Hsu,
  "Designing Proactive Thought Partners for Writing", arXiv:2609.01588
  (September 2026). Venue not stated.
- **Contribution:** A one-week study of 16 writers with AI partners that
  step in on their own.
- **Findings:** Ignoring a suggestion was the most common response (58%) and
  kept the writer's flow; a trigger such as a pause says when to check, not
  whether to step in; suggestions phrased as questions kept a sense of
  control; the authors suggest keeping suggesting apart from permission to
  edit.
- **For ANNE:** P014 (adaptation to the author's cognitive activity), which
  the spec names but does not explain, and P012.
- **In Nabokov:** Not built. Agents act only when called.
- **Limits:** Small, short study; does not measure writing quality.
- **Checked:** <https://arxiv.org/pdf/2609.01588>

## Not yet covered

- Wider research on structured narrative memory (for example plan-and-check
  methods after Re3) needs a proper literature search.
- Feature details of products were taken only from the pages checked; a
  hands-on look at each would add more.
