#!/usr/bin/env bash
# A small synthetic demo project: what M1 can do, command by command.
# The text is made up for the demo; it is not from any real manuscript.
# Usage: bash apps/nabokov/examples/demo.sh [path/to/nabokov]
# Leaves the database in a temporary folder and prints its path.
set -eu
n="${1:-nabokov}"
dir="$(mktemp -d)"
export NABOKOV_DB="$dir/demo.db" NABOKOV_PROJECT="Harbour Lights"
# Print each command as you would type it, then run it.
run() {
  printf '$ nabokov'
  for word in "$@"; do
    case "$word" in
      *\"*) printf " '%s'" "$word" ;;
      *[[:space:],\'\~]*) printf ' "%s"' "$word" ;;
      *) printf ' %s' "$word" ;;
    esac
  done
  echo; "$n" "$@"; echo
}
run init
run project create "Harbour Lights"
run add --kind idea --title "The lighthouse keeper" \
  --content "A keeper who answers the letters that wash ashore." \
  --tag character:Vera --tag theme:loss --date fictional:~1999 --importance high
run add --kind scene_draft --title "Ferry at dusk" \
  --content "The ferry came in late, and Vera counted the lights twice." \
  --tag character:Vera --tag place:harbour --date fictional:1999-06 --language en --editorial drafted
run add --kind character_insight --title "Why Vera stays" \
  --content "She stays because leaving would mean reading her own letter." \
  --tag character:Vera --metadata '{"pov":"Vera"}'
run link 2 expands 1 --note "same summer"
run link 3 explains 2
run source add --type book --title "A Synthetic Atlas of Coasts" --date 1955
run canon 2 candidate --reason "first full scene"
run revise 2 --content "The ferry came in late, and Vera counted the harbour lights twice."
run set 2 --editorial revised
run list --tag character:Vera
run search harbour
run related 1 --depth 2
run tags
run history 2
run events
run doctor
run backup "$dir/backup.db"
echo "database: $NABOKOV_DB"
