#!/usr/bin/env bash
# NFR-017: run the CLI sample script (tools/contracts/cli_samples.sh) twice
# on the test clock and compare the two databases. Each command gets its own
# test clock start, an hour after the one before, through a wrapper around
# the binary. Prints "same" when every table matches row for row, or the
# first rows that differ. schema_migrations.applied_at is left out: SQLite
# stamps it itself, and it records when the file was set up, not the story.
# With NO_TEST_CLOCK=1 it runs without the test clock, to show the check
# would catch a difference.
# Usage: bash tools/contracts/repeatable.sh path/to/nabokov WORK
set -eu
n="$1"; work="$2"; mkdir -p "$work"
here="$(cd "$(dirname "$0")/../.." && pwd)"
for run in a b; do
  rm -rf "$work/$run"; mkdir -p "$work/$run"
  wrap="$work/$run/nabokov"
  cat >"$wrap" <<WRAP
#!/usr/bin/env bash
state="$work/$run/commands"
c=\$(( \$(cat "\$state" 2>/dev/null || echo 0) + 1 )); echo "\$c" >"\$state"
printf '%s\\t%s\\n' "\$c" "\$*" >>"$work/$run/commands.log"
[ "\${NO_TEST_CLOCK:-}" = 1 ] || export NABOKOV_TEST_CLOCK="\$(date -u -d "@\$((1767225600 + c * 3600))" +%Y-%m-%dT%H:%M:%SZ)"
exec "$n" "\$@"
WRAP
  chmod +x "$wrap"
  bash "$here/tools/contracts/cli_samples.sh" "$wrap" "$work/$run/out" >/dev/null
done
python3 -I - "$work/a/out/samples.db" "$work/b/out/samples.db" <<'PY'
import sqlite3, sys
a, b = (sqlite3.connect(p) for p in sys.argv[1:3])
def rows(db):
    tables = [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
    def select(t):
        if t == "schema_migrations":
            return "SELECT version, name FROM schema_migrations"
        return f'SELECT * FROM "{t}"'
    return {t: sorted(db.execute(select(t)).fetchall(), key=repr) for t in tables}
ra, rb = rows(a), rows(b)
diffs = []
for t in sorted(set(ra) | set(rb)):
    if ra.get(t) != rb.get(t):
        x, y = ra.get(t, []), rb.get(t, [])
        first = next((i for i, (p, q) in enumerate(zip(x, y)) if p != q), min(len(x), len(y)))
        diffs.append(f"{t}: row {first + 1} differs ({len(x)} and {len(y)} rows)\n  {x[first] if first < len(x) else None}\n  {y[first] if first < len(y) else None}")
events = len(ra.get("domain_events", []))
print("same" if not diffs else "\n".join(diffs[:5]))
print(f"{events} events")
PY
