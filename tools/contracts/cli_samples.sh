#!/usr/bin/env bash
# FR-CON-002: run every read command with --json on a small synthetic
# project and save each output as OUT/<command>.json, for check_cli.py.
# Usage: bash tools/contracts/cli_samples.sh path/to/nabokov OUT
set -eu
n="$1"; out="$2"; mkdir -p "$out"
here="$(cd "$(dirname "$0")/../.." && pwd)"
fx="$here/apps/nabokov/examples/fixtures/conversations"
db="$out/samples.db"; rm -f "$db"
export NABOKOV_DB="$db" NABOKOV_PROJECT=Samples
q() { "$n" "$@" >/dev/null; }
q init; q project create Samples
q add --kind idea --title "The keeper" --content "A keeper who answers letters." --tag theme:loss \
  --date fictional:~1999 --importance high --language en --metadata '{"pov":"Vera"}'
q add --kind scene_draft --title "Ferry" --content "The ferry came in late." --tag place:harbour
q revise 2 --content "The ferry came in late, lights counted twice."
q link 2 expands 1 --note "same harbour"
q canon 1 candidate --reason "a strong start"
q source add --type book --title "A Synthetic Atlas" --author "Ada Example" --date 1955
q conversation import "$fx/storm.md"
q span add 1 --from SRC-000002 --message 1
q composition create --title "Chapter one" --form chapter
# Context sections: each kind lands in its own part of the package.
q canon 1 approved --reason "the book's start"
"$n" canon 2 approved --reason "agents may not" --as agent:researcher >/dev/null 2>&1 || true
q add --kind character_insight --title "Vera" --content "Vera counts things when she is afraid."
q add --kind creative_constraint --title "No dates" --content "Never name the year."
q add --kind authorial_decision --title "One night" --content "The ferry chapter covers one night."
q add --kind unresolved_question --title "Who wrote?" --content "Who wrote the first letter?"
q add --kind research_note --title "Ferry times" --content "Night ferries ran every two hours."
q add --kind observation --title "Calm sea" --content "The sea was calm that night."
for k in 3 4 5 6 7; do q link "$k" supports 2; done
q link 8 contradicts 2 --note "the storm conversation says rough"
q composition add 1 2; q composition add 1 1 --pin-current --note opening
# A chapter held inside an act (FR-CMP-005).
q composition create --title "Act one" --form act; q composition add 2 CMP-000001
# Entities: a real person, a fictional character based on them, a tag
# promoted to a place, one mention by hand.
q tag 2 place:Grey-Harbour
q entity add --kind person --name "Vera Example" --reality real --alias "V. Example" --external-id Q0
q entity add --kind character --name Vera --reality fictional --based-on PER-000001 --historical "Vera Keeper"
q entity mention CHR-000002 3
# Relationships: time-bound with evidence, a belief, one superseded.
q relation add CHR-000002 "is modelled on" PER-000001 --from 1990 --to "before 2001" \
  --evidence SRC-000001 --evidence 7 --confidence 60 --context "the atlas years"
q relation add CHR-000002 trusts PER-000001 --world belief:CHR-000002 --status contested
q relation add CHR-000002 admires PER-000001 --supersedes REL-000001 --status hypothetical
# Statements: a value with evidence for and against, true in the fiction
# and false in a belief, one superseded.
q statement add PER-000001 lived_in --value "a lighthouse" --world real --from 1990 --to 2000 \
  --supports SRC-000001 --contradicts 7 --confidence 70 --context "the atlas years"
q statement add CHR-000002 trusts PER-000001 --status fictionally_established
q statement add CHR-000002 trusts PER-000001 --not --world belief:CHR-000002
q statement add PER-000001 lived_in --value "a harbour house" --world real --supersedes STM-000001
# Timeline: a period open at the end and one open at the start.
q relation add CHR-000002 writes_to PER-000001 --from 1998
q statement add CHR-000002 believes --value "the letters are from her mother" --world belief:CHR-000002 --to 1999
# Contradictions: an opposite claim in the fiction, and two values with
# evidence against one of them.
q statement add CHR-000002 trusts PER-000001 --not
q statement add PER-000001 born_in --value 1950 --world real --contradicts 7
q statement add PER-000001 born_in --value 1952 --world real
# A possible world (N12.1): left out of canon views unless asked for.
q statement add PER-000001 born_in --value 1949 --world possible:other-birth --from 1949
# How a belief was learned (N12.2).
q statement add PER-000001 born_in --value 1950 --world belief:CHR-000002 --basis told --told-by PER-000001
q statement add CHR-000002 trusts PER-000001 --world reader --basis suspects
# Author model: a preference, a scoped constraint, one removed.
q author add --kind preference --text "Short chapters"
q author add --kind constraint --text "No one survives the ferry" --scope "part two"
q author add --kind current_intention --text "Finish the harbour chapters"
q author remove AUT-000003 --reason "done early"
q action propose link --target 1 --target 2 --motivation "Both mention the keeper" --observation "same lamp" --risk "may be a coincidence" --as agent:helper
q action propose research --target 2 --motivation "Check when the lamp was lit" --as agent:helper
q action propose promote_to_canon --target 1 --motivation "It is settled" --as agent:helper
q proposal decline 1 --reason "a coincidence"
# Autonomy: one active policy, one revoked, at the delegated level.
q autonomy set delegated --reason "trying policies"
q policy grant summarize --kind scene_draft --provider mock --max-tokens 2000 --until 2099-12-31 --reason "drafts only"
q policy grant summarize --max-tokens 500 --private --max-depth 2 --reason "a wider test"
q policy revoke POL-000002 --reason "too wide"
# Runs: one done, one held and cancelled.
q run start annotate --input '{"artifact":"1","tags":["theme:sea"]}' --input '{"artifact":"2","tags":["place:dock"]}'
q run start annotate --input '{"artifact":"2","tags":["mood:quiet"]}' --hold
q run cancel RUN-000002 --reason "not now"
# Plans: one waiting at its gate, one cancelled.
q plan create --title "Tag the pier, then make it canon" --step '{"action":"annotate","input":{"artifact":"2","tags":["place:pier"]}}' --step '{"action":"promote_to_canon","input":{"artifact":"2","reason":"it holds"},"after":[1],"gate":true}'
q plan run PLN-000001
q plan create --title "Link the two" --step '{"action":"link","input":{"from":"2","type":"references","to":"1"}}'
q plan cancel PLN-000002 --reason "not now"
# Feedback: the declined proposal above is feedback already; one accepted,
# then modified and revoked.
q proposal accept PRP-000002 --reason "worth checking"
q feedback give PRP-000002 modified --note "check the logbook too"
q feedback give PRP-000002 revoked --note "found it myself"
j() { name="$1"; shift; "$n" "$@" --json > "$out/$name.json"; }
j project_list project list
j version version
j privacy privacy
j get get 1
j list list
j search search keeper
j history history 2
j show show 2 1
j events events
j diff diff 2
j related related 1
j tags tags
j source_get source get SRC-000001
j source_list source list
j source_search source search lamp
j conversation_show conversation show SRC-000002
j conversation_list conversation list
j composition_list composition list
j composition_show composition show CMP-000001
j composition_show@nested composition show CMP-000002
j entity_promote entity promote place:Grey-Harbour --reality fictional
j entity_get entity get CHR-000002
j entity_list entity list
j entity_search entity search vera
j relation_get relation get REL-000001
j relation_list relation list --all
j statement_get statement get STM-000001
j statement_list statement list --all
j statement_list@possible statement list --with-possible
j world_list world list
j knowledge knowledge CHR-000002
j knowledge@reader knowledge reader
j meaning_status@off meaning status
j meaning_index meaning index --model mock/mock-embed
j meaning_status meaning status
j meaning_search meaning search keeper lighthouse
j web_sessions web sessions
j web_log web sessions --log
j web_sign_out web sign-out --all
j author_get author get AUT-000002
j author_list author list --all
j proposal_get proposal get PRP-000002
j proposal_get@decided proposal get PRP-000001
j proposal_list proposal list
j inbox inbox
j autonomy autonomy
j autonomy_check autonomy check summarize --target 2 --provider mock --as agent:helper
j autonomy_check@blocked autonomy check promote_to_canon --target 1 --as agent:helper
j policy_get policy get POL-000001
j policy_get@revoked policy get POL-000002
j policy_list policy list
j run_get run get RUN-000001
j run_get@cancelled run get RUN-000002
j run_get@started run start link --input '{"from":"1","type":"references","to":"2"}' --as agent:helper
j run_list run list
j plan_get plan get PLN-000001
j plan_get@cancelled plan get PLN-000002
j plan_list plan list
j contradictions contradictions
j feedback_get feedback get FBK-000002
j feedback_list feedback list
j run_get@model run start summarize --input '{"artifact":"2"}' --model mock/mock-small --max-tokens 2000
j models models
# Extraction with scripted mock replies (N11.3): candidates, then a review.
export NABOKOV_MOCK_RULES="$here/apps/nabokov/examples/fixtures/mock/extract-storm.json"
j run_get@extract run start extract --input '{"source":"SRC-000002"}' --model mock/mock-small --max-tokens 9000
unset NABOKOV_MOCK_RULES
j candidate_list candidate list
j candidate_get candidate get CND-000001
j candidate_get@kept candidate keep CND-000001
q candidate discard CND-000002 --reason "not needed"
j candidate_get@discarded candidate get CND-000002
# Creative opportunities (N11.5): one pair by theme and date, then decisions.
q add --kind idea --title "Unsent letters" --content "A drawer of letters never sent." --tag theme:loss --date fictional:1999
j opportunity_discover opportunity discover
j opportunity_list opportunity list
j opportunity_get opportunity get OPP-000001
j inbox@opportunities inbox
j opportunity_get@accepted opportunity accept OPP-000001 --note "a pair for the ferry chapter"
j opportunity_discover@none opportunity discover
# Subscriptions (N11.6): the keeper watches its theme; a revision of a
# piece written earlier is compared only when checked.
lost=$("$n" add --kind idea --title "Lost letters" --content "Letters lost in the post." --tag theme:loss --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["alias"])')
j subscription_get subscription add 1 --reason "follow the keeper"
j subscription_check@none subscription check
q revise "$lost" --content "Letters lost in the post, found years later."
j subscription_check subscription check
j subscription_list subscription list
j subscription_get@cancelled subscription cancel SUB-000001 --reason "settled"
# Inferences about the author (N11.4): an AI tool's guesses, with evidence;
# one is confirmed, one rejected, and two stay held for the context package.
j inference_get inference add --text "Prefers night scenes" --evidence 2 --as agent:samples
q inference add --text "Long chapters" --evidence 2 --differs-from AUT-000001 --as agent:samples
j inference_get@rejected inference reject INF-000002 --reason "I said short chapters"
j inference_get@confirmed inference confirm INF-000001
q inference add --text "Likes the harbour" --evidence 1 --as agent:samples
q inference add --text "Wants long scenes" --evidence 1 --differs-from AUT-000001 --as agent:samples
j inference_list inference list
j action_list action list
j action_list@partial action list --status partial
j action_show action show build_context
j action_show@canon action show promote_to_canon
j action_show@summarize action show summarize
j canon canon
j timeline timeline
j timeline@possible timeline --with-possible
j canon_history canon history
j context_build context build --objective "Write the ferry scene" --from 2
# A tight budget, so that omissions are filled too.
j context_build@tight context build --objective "Write the ferry scene" --from 2 --max-tokens 420
j doctor doctor
