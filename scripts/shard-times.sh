#!/usr/bin/env bash
# Prints each app test shard's phases (build, boot and install, testing) and its UI test classes'
# times, from a CI run's logs, for balancing the shards (docs/testing.md, "Balancing the shards").
#   scripts/shard-times.sh            the latest run on the current branch
#   scripts/shard-times.sh <run id>   a given run (gh run list shows the ids)
# Needs the GitHub CLI (gh), signed in.
set -euo pipefail

run=${1:-$(gh run list --branch "$(git branch --show-current)" --workflow ci.yml --limit 1 \
  --json databaseId -q '.[0].databaseId')}
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

gh run view "$run" --json jobs \
  -q '.jobs[] | select(.name | startswith("App tests")) | "\(.databaseId) \(.name)"' |
while read -r job name; do
  # gh run view's log has the job's and step's names in front of each line: keep the rest.
  # (gh api's raw log needs --allow-escape-sequences, which older versions of gh don't have.)
  if ! gh run view "$run" --job "$job" --log 2> "$logs/$job.err" | cut -f3- > "$logs/$job.log"; then
    : # a job still running has no log yet; gh's own error is shown below
  fi
  echo "== $name"
  python3 - "$logs/$job.log" <<'EOF'
import collections, datetime, re, sys

text = open(sys.argv[1], encoding="utf-8-sig", errors="replace").read()
lines = [re.sub(r"\x1b\[[0-9;]*m", "", l.lstrip("\ufeff")) for l in text.splitlines()]
lines = [l for l in lines if l[:2] == "20"]  # timestamped (each step's first line has a BOM)
if not lines:
    err = open(sys.argv[1][:-4] + ".err", errors="replace").read().strip()
    print("   no log" + (f": {err.splitlines()[0]}" if err else " (still running, or skipped)"))
    sys.exit()
at = lambda l: datetime.datetime.fromisoformat(l[:26])
def first(pattern):
    return next((at(l) for l in lines if re.search(pattern, l)), None)
# The Test step's first line: make itself before 0.44.0, then the stall watcher's folder.
make = first(r"Run (make test-shard|mkdir -p build)")
links = [at(l) for l in lines if re.match(r"^\S+ Ld ", l)]
built = max(links) if links else None
started = first(r"Test Suite '(All tests|Selected tests)' started")
ended = first(r"\*\* TEST (EXECUTE )?(SUCCEEDED|FAILED)")
minutes = lambda a, b: f"{(b - a).total_seconds() / 60:.1f}" if a and b else "?"
ran = next((l[29:].strip() for l in lines if re.search(r"Shard \d ran", l)), "")
print(f"   build {minutes(make, built)} | warm-up, boot and install {minutes(built, started)} | "
      f"testing {minutes(started, ended)} min   {ran}")
for l in lines:
    if "warm-up: " in l and "scripts/" not in l:
        print("   " + l[l.index("warm-up: "):])
classes = collections.defaultdict(float)
for m in re.finditer(r"Test Case '-\[TerminatorUITests\.(\w+) \w+\]' (?:passed|failed) \(([\d.]+) seconds\)", text):
    classes[m.group(1)] += float(m.group(2))
for name, seconds in sorted(classes.items(), key=lambda kv: -kv[1]):
    print(f"   {name:<24} {seconds:5.0f} s")
if started and ended:
    rest = (ended - started).total_seconds() - sum(classes.values())
    print(f"   {'the rest (unit tests, overhead)':<24} {max(rest, 0):5.0f} s")
EOF
done
