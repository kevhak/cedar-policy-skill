#!/usr/bin/env bash
# cedar-review.sh — render a Cedar project's executable spec (cedartests.json)
# as a decision matrix a human can review, then cross-check it against EARS.md,
# STORIES.md, and the policy set.
#
# Why this exists: STORIES.md is written by hand (or by an agent) and can drift
# from what the engine actually enforces. This report is *derived* from the
# tests, so a reviewer reads ground truth: every request, the entity data that
# decided it, the expected result, and the policies that determined it. Read it
# next to EARS.md, one requirement at a time, and ask "is this what we meant?"
#
# Usage:
#   cedar-review.sh [PROJECT_DIR] > REVIEW.md
#
# Needs `jq` and the `cedar` CLI. Looks in PROJECT_DIR (default: current dir)
# for the same files as cedar-check.sh, plus EARS.md and STORIES.md (optional).
# Override with env vars: SCHEMA, POLICIES, TESTS, LINKS, LEVEL (default 1).
#
# Exit: 0 if no traceability ERRORs; 1 otherwise. WARNs are advisory.

set -uo pipefail
DIR="${1:-.}"
cd "$DIR" || { echo "FAIL: cannot cd to $DIR"; exit 1; }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }

# --- locate files (same rules as cedar-check.sh) ---------------------------
SCHEMA="${SCHEMA:-$(ls -1 *.cedarschema 2>/dev/null | head -1)}"
[[ -z "$SCHEMA" ]] && SCHEMA=$(ls -1 *.cedarschema.json 2>/dev/null | head -1)
POLICIES="${POLICIES:-}"
[[ -z "$POLICIES" && -f policies.cedar ]] && POLICIES=policies.cedar
[[ -z "$POLICIES" ]] && POLICIES=$(ls -1 *.cedar 2>/dev/null | head -1)
TESTS="${TESTS:-cedartests.json}"
LINKS="${LINKS:-cedartemplatelinks.json}"
LEVEL="${LEVEL:-1}"
[[ -f "$TESTS" ]] || { echo "FAIL: no $TESTS to review"; exit 1; }
[[ -f "$POLICIES" ]] || { echo "FAIL: no policy file found"; exit 1; }

SCHEMA_FMT_ARGS=()
[[ "$SCHEMA" == *.json ]] && SCHEMA_FMT_ARGS=(--schema-format json)
LINK_ARGS=()
[[ -f "$LINKS" ]] && LINK_ARGS=(-k "$LINKS")

ERRORS=0
err()  { echo "- **ERROR** $*"; ERRORS=$((ERRORS+1)); }
warn() { echo "- WARN $*"; }

# Lowest level (0..LEVEL_MAX) at which the policy set validates; "none" if not.
min_level() {
  local l
  for l in 0 1 2 3 4 5; do
    if cedar validate --schema "$SCHEMA" ${SCHEMA_FMT_ARGS[@]+"${SCHEMA_FMT_ARGS[@]}"} \
        --policies "$POLICIES" ${LINK_ARGS[@]+"${LINK_ARGS[@]}"} --level "$l" >/dev/null 2>&1; then
      echo "$l"; return
    fi
  done
  echo "none (>5 or invalid)"
}

echo "# Authorization model review"
echo
echo "Generated from \`$TESTS\` by \`cedar-review.sh\` — do not edit by hand."
echo
echo "- schema: \`$SCHEMA\`, policies: \`$POLICIES\`, links: \`$([[ -f "$LINKS" ]] && echo "$LINKS" || echo none)\`"
echo "- tests: $(jq length "$TESTS")"
echo "- lowest passing validation level: **$(min_level)** (target: $LEVEL)"
echo

# --- 1. decision matrix ----------------------------------------------------
# Entity values are shown without the namespace; entity refs as Type::id.
# The "entity data" column is the test's own entities array — when tests carry
# only the level-1 slice it is exactly what the entity store must return.
echo "## Decision matrix"
echo
echo "| # | req | result | principal | action | resource | context | entity data | determined by |"
echo "| - | --- | ------ | --------- | ------ | -------- | ------- | ----------- | ------------- |"
jq -r '
  def short: capture("(?<t>[A-Za-z_][A-Za-z0-9_]*)::\"(?<i>.*)\"$") | "\(.t)::\(.i)";
  def euid: "\(.type|sub("^.*::";""))::\(.id)";
  def val: if type == "object" and has("__entity") then (.__entity|euid)
           elif type == "array" then "[" + (map(val)|join(", ")) + "]"
           elif type == "object" then "{" + (to_entries|map("\(.key): \(.value|val)")|join(", ")) + "}"
           else tostring end;
  def ent: "**\(.uid|euid)**"
           + (if (.parents|length) > 0 then " in [" + (.parents|map(euid)|join(", ")) + "]" else "" end)
           + (if (.attrs|length) > 0 then " " + (.attrs|val) else "" end);
  to_entries[] | .key as $i | .value |
  [ ($i+1|tostring),
    ((.name // "") | (capture("^(?<id>[A-Z]+-[0-9]+)").id // "—")),
    (.decision|ascii_upcase),
    (.request.principal|short),
    (.request.action|short),
    (.request.resource|short),
    (if (.request.context // {}) == {} then "—" else (.request.context|val) end),
    ((.entities // []) | map(ent) | join("<br>")),
    (if (.reason|length) == 0 then "(default deny)" else (.reason|join(", ")) end)
  ] | "| " + (map(gsub("\\|"; "\\|")) | join(" | ")) + " |"
' "$TESTS"
echo

# --- 2. coverage per requirement ------------------------------------------
echo "## Coverage by requirement"
echo
echo "| req | ALLOW tests | DENY tests |"
echo "| --- | ----------- | ---------- |"
COVERAGE=$(jq -r '
  map({id: ((.name // "") | (capture("^(?<id>[A-Z]+-[0-9]+)").id // "—")), d: .decision})
  | group_by(.id)[] | [.[0].id, (map(select(.d=="allow"))|length), (map(select(.d=="deny"))|length)]
  | @tsv' "$TESTS" | sort -t- -k1,1 -k2,2n)
echo "$COVERAGE" | awk -F'\t' '{print "| " $1 " | " $2 " | " $3 " |"}'
echo

# --- 3. traceability checks -----------------------------------------------
echo "## Traceability checks"
echo
TEST_IDS=$(echo "$COVERAGE" | cut -f1 | sort -u)
if [[ -f EARS.md ]]; then
  EARS_IDS=$(grep -oE '\*\*[A-Z]+-[0-9]+:\*\*' EARS.md | tr -d '*:' | sort -u)
  for id in $(echo "$EARS_IDS" | grep '^AR-'); do
    echo "$TEST_IDS" | grep -qx "$id" || err "$id is in EARS.md but no test verifies it"
  done
  for id in $TEST_IDS; do
    echo "$EARS_IDS" | grep -qx "$id" || err "tests named $id trace to no requirement in EARS.md"
  done
else
  warn "no EARS.md — requirement traceability not checked"
fi

# A requirement tested only one way has no boundary case under its own ID.
echo "$COVERAGE" | awk -F'\t' '$1 ~ /^AR-/ && ($2 == 0 || $3 == 0) {
  print "- WARN " $1 " has only " ($2 == 0 ? "DENY" : "ALLOW") " tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)" }'

# Every policy and link should determine at least one test's decision.
DETERMINING=$(jq -r '.[].reason[]' "$TESTS" | sort -u)
POLICY_IDS=$(cedar translate-policy --direction cedar-to-json --policies "$POLICIES" 2>/dev/null \
  | jq -r '.staticPolicies | keys[]')
LINK_IDS=$([[ -f "$LINKS" ]] && jq -r '.[].link_id' "$LINKS")
for id in $POLICY_IDS $LINK_IDS; do
  echo "$DETERMINING" | grep -qx "$id" || err "policy/link \`$id\` never determines a test decision — untested, or dead"
done

if [[ -f STORIES.md ]]; then
  ROWS=$(grep -ciE '^\|[[:space:]]*(ALLOW|DENY)[[:space:]]*\|' STORIES.md)
  NTESTS=$(jq length "$TESTS")
  [[ "$ROWS" == "$NTESTS" ]] || err "STORIES.md has $ROWS ALLOW/DENY rows but $TESTS has $NTESTS tests"
  for id in $(echo "$TEST_IDS" | grep '^AR-'); do
    grep -qE "^#+ .*\b$id\b" STORIES.md || err "$id has tests but no STORIES.md heading cites it"
  done
else
  warn "no STORIES.md — human-readable spec not checked"
fi
[[ $ERRORS -eq 0 ]] && echo "- no traceability errors"
echo
exit $(( ERRORS > 0 ? 1 : 0 ))
