#!/usr/bin/env bash
# Loads "The Saffron Table", the synthetic demo project (FR-DEMO-001..003).
#
#   bash apps/nabokov/examples/demo/load.sh DB [path/to/nabokov]
#
# Every person, company, restaurant, event and source in it is invented for
# the demo. None of it is from a real manuscript or a real life. The story
# question: could two tech executives and a food journalist have shared a
# private dinner in Lisbon in November 2017?
#
# The demo keeps evidence apart from invention (FR-DEMO-002): what the
# invented sources say is `supported`, guesses are `hypothetical`, and what
# the novel decides is `fictionally_established` or `author_confirmed`, and
# open questions stay `unverified`.
# Within the story world the sources are "real"; outside it they are made up.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[ $# -ge 1 ] || { echo "usage: load.sh DB [path/to/nabokov]" >&2; exit 2; }
n="${2:-nabokov}"
export NABOKOV_DB="$1" NABOKOV_PROJECT="The Saffron Table"

# Run a command and keep the first word of its output: the new alias.
new() { "$n" "$@" | awk 'NR == 1 { print $1 }'; }
quiet() { "$n" "$@" >/dev/null; }

quiet init
quiet project create "The Saffron Table"

# Sources inside the story world.
programme="$(new source add --type document --title "Atlantic Founders Forum 2017: programme" \
  --author "Atlantic Founders Forum" --date 2017-11-07 \
  --notes "Invented for the demo. Three days of talks in Lisbon, 7 to 9 November 2017.")"
column="$(new source add --type article --title "Eleven courses at Casa Alvor" \
  --author "Paloma Quist" --date 2017-11-12 \
  --notes "Invented for the demo. Restaurant column in The Long Table magazine.")"
interview="$(new source add --type video --title "Osei on trust, a long interview" \
  --author "Northside Radio" --date 2019-04-02 \
  --notes "Invented for the demo. Daniel Osei talks about the press.")"
chat="$("$n" conversation import "$here/brainstorm.md" | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^SRC-/) { print $i; exit } }')"

# Research notes: what the invented sources say.
r_programme="$(new add --kind research_note --title "Varga and Osei both speak in Lisbon, 7 to 9 November 2017" \
  --content "The programme lists Ilse Varga (Corvid Labs) on 7 November and Daniel Osei (Lumen Freight) on 8 November. Both are in Lisbon for at least one shared evening." \
  --epistemic supported --date historical:2017-11-07..2017-11-09 \
  --tag character:Ilse --tag character:Daniel --tag place:Lisbon --tag thread:dinner)"
quiet span add "$r_programme" --from "$programme" --locator "pp. 4 and 9" --quote "Ilse Varga, Corvid Labs, 7 November"
r_column="$(new add --kind research_note --title "Quist's column: a table of people who build software" \
  --content "Quist's column of 12 November describes eleven courses at Casa Alvor and 'a table of people who build software'. It names no one." \
  --epistemic supported --date historical:2017-11-12 \
  --tag character:Paloma --tag place:Casa-Alvor --tag thread:dinner)"
quiet span add "$r_column" --from "$column" --locator "paragraph 3" --quote "a table of people who build software"
r_interview="$(new add --kind research_note --title "Osei, 2019: never off the record with a journalist" \
  --content "In 2019 Osei says he has never eaten with a journalist off the record. It is his own claim, made two years later." \
  --epistemic supported --date historical:2019-04-02 \
  --tag character:Daniel --tag thread:dinner)"
quiet span add "$r_interview" --from "$interview" --locator "41:10"

# Hypotheses: what might be true.
h_guests="$(new add --kind historical_hypothesis --title "The software people at Casa Alvor were Varga and Osei" \
  --content "If both were in Lisbon on 8 November, the unnamed table in the column could be theirs. Nothing names them." \
  --epistemic hypothetical --date historical:2017-11-08 \
  --tag character:Ilse --tag character:Daniel --tag character:Paloma --tag thread:dinner --importance high)"
quiet span add "$h_guests" --from "$chat" --message 2 --quote "That makes the dinner possible. It does not make it true."
quiet link "$h_guests" derived_from "$r_programme" --note "same evening in Lisbon"
quiet link "$h_guests" derived_from "$r_column"
quiet link "$r_interview" contradicts "$h_guests" --note "only if he kept his rule" --epistemic contested
h_invite="$(new add --kind narrative_hypothesis --title "Paloma invites them to test a story" \
  --content "Paloma books the table herself. She wants to see whether two rivals will talk when the food is good enough." \
  --epistemic hypothetical --tag character:Paloma --tag thread:dinner)"
quiet link "$h_invite" expands "$h_guests" --epistemic hypothetical --note "a reason for the table, if there was one"

# Characters and preferences: invented, so fictionally established.
c_paloma="$(new add --kind character_insight --title "Paloma judges people by how they speak to the waiter" \
  --content "She never takes notes at the table. She remembers who thanked the waiter and who did not." \
  --epistemic fictionally_established --tag character:Paloma)"
c_ilse="$(new add --kind character_insight --title "Ilse orders for the whole table" \
  --content "Ilse orders before anyone opens the menu. She calls it saving time; the others call it something else." \
  --epistemic fictionally_established --tag character:Ilse)"
p_daniel="$(new add --kind observation --title "Daniel does not drink and eats no meat" \
  --content "Daniel stopped drinking in 2014 and eats no meat. The kitchen must notice without being told." \
  --epistemic fictionally_established --tag character:Daniel --subtype preference)"
quiet link "$c_ilse" contradicts "$p_daniel" --note "she orders the lamb for everyone"

# Dialogue variants and a philosophical note.
d_one="$(new add --kind dialogue_fragment --title "Variant A: do you write about everyone?" \
  --content "\"Do you write about everyone you eat with?\" \"Only the ones who ask.\"" \
  --epistemic fictionally_established --tag character:Daniel --tag character:Paloma --tag thread:dinner)"
d_two="$(new add --kind dialogue_fragment --title "Variant B: is this on the record?" \
  --content "\"Is this on the record?\" \"Nothing is on the record until the dessert.\"" \
  --epistemic fictionally_established --tag character:Daniel --tag character:Paloma --tag thread:dinner)"
quiet link "$d_two" revises "$d_one" --note "two takes on the same moment"
f_contract="$(new add --kind philosophical_concept --title "A dinner is a contract nobody signs" \
  --content "Everyone at the table agrees to terms nobody says aloud: what can be repeated, who pays, who leaves first." \
  --epistemic author_confirmed --tag theme:trust)"
quiet link "$f_contract" explains "$d_two"

# Open questions.
q_bill="$(new add --kind unresolved_question --title "Who paid the bill?" \
  --content "If Paloma paid, the column is a review. If Ilse paid, it is a favour. The column does not say." \
  --epistemic unverified --tag thread:dinner)"
q_booked="$(new add --kind unresolved_question --title "Who booked the table, and under what name?" \
  --content "Casa Alvor takes bookings by phone only. A name in the book would settle the guest list." \
  --epistemic unverified --tag thread:dinner)"

# Rules for the whole project.
quiet add --kind methodological_principle --title "Evidence and invention stay apart" \
  --content "A sourced fact is supported only when a source says it. Everything the novel adds is fictionally established, never supported." \
  --epistemic author_confirmed
quiet add --kind creative_constraint --title "The book never says whether the dinner happened" \
  --content "The reader gets the column and the scene, never a verdict." \
  --epistemic author_confirmed

# Scene drafts: the main one is revised twice.
s_dinner="$(new add --kind scene_draft --title "Casa Alvor, the first course" \
  --content "Paloma arrived first and chose the chair facing the kitchen." \
  --epistemic fictionally_established --date fictional:2017-11-08 \
  --tag character:Paloma --tag place:Casa-Alvor --tag thread:dinner --editorial raw)"
quiet revise "$s_dinner" --content "Paloma arrived first and chose the chair facing the kitchen. Ilse came in already ordering."
quiet revise "$s_dinner" --content "Paloma arrived first and chose the chair facing the kitchen. Ilse came in already ordering. Daniel asked for water and watched the waiter's hands."
quiet set "$s_dinner" --editorial drafted
quiet link "$s_dinner" derived_from "$h_invite"
quiet link "$s_dinner" combines "$d_two"
quiet span add "$s_dinner" --from "$chat" --message 4 --quote "He breaks his own rule once, and the book never says why."
s_cancelled="$(new add --kind scene_draft --title "Alternative: the dinner never happens" \
  --content "Paloma ate alone at Casa Alvor and wrote the table she wished she had seen." \
  --epistemic fictionally_established --date fictional:2017-11-08 \
  --tag character:Paloma --tag place:Casa-Alvor --tag thread:dinner)"
quiet span add "$s_cancelled" --from "$chat" --message 5 --quote "the dinner never happens and Paloma invents it for the column"
quiet link "$s_cancelled" contradicts "$s_dinner"
s_later="$(new add --kind scene_draft --title "2023: Paloma rereads the column" \
  --content "Six years later Paloma found the column in a box and could not remember who had ordered the lamb." \
  --epistemic fictionally_established --date fictional:2023-03 \
  --tag character:Paloma --tag thread:dinner)"
quiet link "$s_later" references "$s_dinner"
quiet link "$s_later" foreshadows "$q_bill" --note "the reader may notice what Paloma forgets"

# One approved decision and one rejected alternative.
decision="$(new add --kind authorial_decision --title "The dinner happens, and chapter 3 shows it" \
  --content "Keep the dinner. Show the first course only; the rest is told by the 2023 scene." \
  --epistemic author_confirmed --canon exploratory)"
quiet link "$decision" supersedes "$s_cancelled"
quiet canon "$decision" candidate --reason "Both versions read well; this one keeps Daniel's broken rule."
quiet canon "$decision" approved --reason "Chosen after reading both drafts aloud."
quiet canon "$s_cancelled" rejected --reason "It turns Paloma into a liar, and the book needs her honest."
quiet canon "$s_dinner" approved --reason "Follows the approved decision."

# Chapter 3 as a composition: the main scene pinned at its last revision.
chapter="$(new composition create --title "Chapter 3: The table" --form chapter \
  --notes "Dinner, then six years later.")"
quiet composition add "$chapter" "$s_dinner" --pin-current
quiet composition add "$chapter" "$d_two" --note "if the scene needs more talk"
quiet composition add "$chapter" "$s_later"

echo "loaded The Saffron Table into $NABOKOV_DB:"
"$n" list | wc -l | awk '{ print "  " $1 " artifacts" }'
"$n" source list | wc -l | awk '{ print "  " $1 " sources" }'
