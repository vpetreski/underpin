#!/usr/bin/env bash
# Checks the switch with TLC. Fails unless the design holds AND every broken variant is refuted for the stated reason.
#   spec/check.sh                every model, four at a time; results in reports/spec/
#   spec/check.sh Model          one model
#   spec/check.sh --container    the same, in a container, for a machine without Java (goes before the model)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# By hand, no tool updates these. Not TLA+ 1.8.0: its jar is built again under the same address, so no hash of it lasts.
readonly VERSION=1.7.4
readonly SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
readonly URL=https://github.com/tlaplus/tlaplus/releases/download/v$VERSION/tla2tools.jar
readonly JAR=spec/.tools/tla2tools-$VERSION.jar
readonly IMAGE=eclipse-temurin:27.0.1.1_4-jre@sha256:e75a6c838b4ae25e225bd1c3d9cec1e705a2f451ab766b14315b93882623267d
readonly OUT=reports/spec

# Model | what TLC must say | what that means. The longest runs first.
readonly MODELS='FourRoutes|No error has been found.|two tenants and two carriers: a step on one route leaves the others alone
TwoOperators|No error has been found.|two operators at once, new code, a new rulebook, a changed date
TwoApplications|No error has been found.|two applications under way at the same time
Liveness|No error has been found.|every application gets a decision, also when the service stays dead
ProofKept|No error has been found.|with the proved versions kept next to the state, no answer changes but by a list that a person signed
NoFallback|Temporal properties were violated.|without the fallback, an application waits forever for a dead service
CheckThenAct|Action property StepIsCertified is violated.|check and act apart: a step forward on a stale certificate
CheckThenActTwoSteps|Action property OneStepAtATime is violated.|check and act apart: two steps in one
HashesNotCompared|Action property StepIsCertified is violated.|a certificate for other code opens the lock
RoutePinned|Action property QuoteIsKept is violated.|the route pinned instead of the answer: a quote changes
StepBackForgets|Invariant BackMeansBack is violated.|an application under way keeps the answer of the service
LateAnswerStored|Invariant BackMeansBack is violated.|an answer that arrives after the step back is stored
SessionNotChecked|Invariant BoundByAPerson is violated.|an agent binds
BindAgain|Invariant BoundOnce is violated.|a repeated bind binds twice
NewDateOldAnswer|Invariant DateIsAnswered is violated.|a changed date keeps the old answer
StepBackLockedToo|Invariant BackIsOpen is violated.|a stale certificate blocks the way back
EvaluatorNotCompared|Invariant OnlySignedChanges is violated.|a signed list of rules lets in code that is on no list
ChangeWithoutTraffic|Action property ChangeIsBacked is violated.|new rules on a route whose answers may be wrong
RulebookAfterTheSwitch|Invariant NobodysAnswerChanged is violated.|the contract as written: after the switch, a rulebook goes live without a proof
QuoteOutlivesTheService|Invariant NoQuoteOutlivesTheService is violated.|reachable: a quote of the service is bound after its route is back in legacy
SecondClimb|Invariant NoSecondClimb is violated.|reachable: a route goes back and reaches service again'

container=no
if [[ ${1:-} == --container ]]; then container=yes; shift; fi
readonly ONLY=${1:-}

one() { # one model: run it, compare, write its result
  local line model expected meaning started log found ok=false counts actions steps trace=null
  line=$(grep "^$1|" <<<"$MODELS") || { echo "no such model: $1" >&2; return 2; }
  IFS='|' read -r model expected meaning <<<"$line"
  started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  log=$(mktemp -d)
  # One worker, so that the counterexample is the shortest one and the counts are the same in every run. A temporary
  # directory of its own, because TLC unpacks its standard modules there and four of them would overwrite each other's.
  java -XX:+UseSerialGC -Xmx1500m -Djava.io.tmpdir="$log" -cp "$JAR" tlc2.TLC -workers 1 -deadlock -difftrace -coverage 60 -metadir "$log/states" \
    -config "spec/$model.cfg" spec/Switch.tla >"$log/out" 2>&1 || true

  found=$(grep -oE 'No error has been found\.|(Invariant|Action property) [A-Za-z]+ is violated\.|Temporal properties were violated\.' "$log/out" | head -1) || true
  [[ $found == "$expected" ]] && ok=true
  # "3117 states generated, 937 distinct states found, ..." and "The depth of the complete state graph search is 10."
  counts=$(sed -nE 's/^([0-9]+) states generated, ([0-9]+) distinct states found, .*/"generated": \1, "distinct": \2/p' "$log/out" | tail -1)
  # "<Publish line 82, col 1 to line 82, col 7 of module Switch>: 1539:40570": the last number is how often it was taken.
  actions=$(sed -n '/^The coverage statistics/h;/^The coverage statistics/!H;${x;p;}' "$log/out" |
    sed -nE 's/^<([A-Za-z]+) line .* of module Switch>: [0-9]+:([0-9]+)$/"\1": \2/p' | paste -sd, - | sed 's/,/, /g')
  if grep -q '^State 1:' "$log/out"; then
    steps=$(sed -nE 's/^State [0-9]+: <([A-Z][A-Za-z]+) line.*/"\1"/p' "$log/out" | paste -sd, - | sed 's/,/, /g')
    trace="[$steps]"
    sed -nE '/^State 1:/,/^The coverage statistics/p' "$log/out" | sed '/^The coverage statistics/d' >"$OUT/$model.txt"
  fi
  # A run that was cut short, or that never took one of the actions, proves less than it says.
  if [[ $expected == No* ]] && ! grep -q ' 0 states left on queue' "$log/out"; then ok=false; fi
  printf '{ "pass": %s, "command": "spec/check.sh %s", "at": "%s",\n  "model": "%s", "meaning": "%s",\n  "expected": "%s", "found": "%s",\n  %s, "depth": %s,\n  "actions": { %s },\n  "counterexample": %s }\n' \
    "$ok" "$model" "$started" "$model" "$meaning" "$expected" "${found:-nothing}" "${counts:-\"generated\": 0, \"distinct\": 0}" \
    "$(sed -nE 's/^The depth of the complete state graph search is ([0-9]+)\.$/\1/p' "$log/out" | grep . || echo 0)" "$actions" "$trace" >"$OUT/$model.json"

  if $ok; then
    printf 'ok    %-24s %-52s %s\n' "$model" "$expected" "$(sed -E 's/"//g' <<<"$counts")"
    [[ $ONLY != "$model" || $trace == null ]] || cat "$OUT/$model.txt"
  else
    printf 'FAIL  %s: expected "%s", found "%s"\n' "$model" "$expected" "${found:-nothing}"
    grep -vE '^ *[|<]' "$log/out" | tail -30
  fi
  rm -r -- "$log"
  $ok
}

if [[ ${1:-} == --one ]]; then one "$2"; exit; fi

mkdir -p spec/.tools "$OUT"
if [[ ! -f $JAR ]]; then
  if command -v curl >/dev/null; then curl -fsSL "$URL"; else docker run --rm ruby:4.1-trixie curl -fsSL "$URL"; fi >"$JAR.part"
  mv "$JAR.part" "$JAR"
fi
if command -v sha256sum >/dev/null; then sum=(sha256sum); else sum=(shasum -a 256); fi
[[ $("${sum[@]}" "$JAR") == "$SHA256 "* ]] || { echo "$JAR does not have the expected SHA-256" >&2; exit 1; }

if [[ $container == yes ]]; then
  # The files are copied in and the results copied out; nothing is mounted.
  name=${CONTAINER_NAME:-underpin-spec-$$}
  trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
  status=0
  COPYFILE_DISABLE=1 tar --exclude spec/states -cf - spec "$OUT" |
    docker run --interactive --name "$name" --network none --cpus 4 --memory 8g "$IMAGE" \
      bash -c 'mkdir /repo && cd /repo && tar xf - 2>/dev/null && exec bash spec/check.sh "$@"' check ${ONLY:+"$ONLY"} || status=$?
  docker cp "$name:/repo/$OUT/." "$OUT" >/dev/null
  exit "$status"
fi

if [[ -n $ONLY ]]; then one "$ONLY"; exit; fi

pass=true
cut -d'|' -f1 <<<"$MODELS" | xargs -P 4 -n 1 "$BASH" spec/check.sh --one || pass=false

# ProofKept has room for every action. One that is never taken there would make all the rest prove less.
actions=$(grep '"actions"' "$OUT/ProofKept.json")
if [[ $actions != *'"Bind": '* || $actions == *': 0'[,\ ]* ]]; then
  echo "FAIL  an action is never taken: $actions"
  pass=false
fi
printf '{ "pass": %s, "command": "spec/check.sh", "at": "%s", "models": %s }\n' \
  "$pass" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(wc -l <<<"$MODELS" | tr -d ' ')" >"$OUT/all.json"
$pass && echo "all models behave as stated; every action was taken"
