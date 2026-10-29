#!/usr/bin/env bash
# cedar-check.sh — validate a Cedar policy set against its schema, then run its
# test suite, reporting a single clear PASS/FAIL. This is the gate to run after
# every change to a schema, policy, or test file.
#
# Why this exists: the raw `cedar` exit codes are easy to misread — `authorize`
# returns 2 for a DENY (a normal outcome, not a failure), and validate/run-tests
# use 0/1. This wrapper collapses "did my model change break anything" into one
# answer so the edit→check loop stays fast and unambiguous.
#
# Usage:
#   cedar-check.sh [PROJECT_DIR]
#
# Looks in PROJECT_DIR (default: current dir) for:
#   - schema:   *.cedarschema        (human) or *.cedarschema.json (JSON)
#   - policies: policies.cedar       (or the single *.cedar file present)
#   - tests:    cedartests.json      (or tests.json; optional, skipped if absent)
# Override any of these with env vars: SCHEMA, POLICIES, TESTS.
#
# LEVEL (default 1) caps the policies' entity-dereference depth via
# `cedar validate --level`: a level-1 policy set needs only the principal,
# resource, and their ancestors from the entity store. Raise it (LEVEL=2) only
# for a deliberate design choice; LEVEL=none skips the level check.
#
# Exit: 0 if validation passes AND (no tests OR all tests pass); 1 otherwise.

set -uo pipefail
DIR="${1:-.}"
cd "$DIR" || { echo "FAIL: cannot cd to $DIR"; exit 1; }

# --- locate files ---------------------------------------------------------
SCHEMA="${SCHEMA:-}"
if [[ -z "$SCHEMA" ]]; then
  SCHEMA=$(ls -1 *.cedarschema 2>/dev/null | head -1)
  [[ -z "$SCHEMA" ]] && SCHEMA=$(ls -1 *.cedarschema.json 2>/dev/null | head -1)
fi
POLICIES="${POLICIES:-}"
if [[ -z "$POLICIES" ]]; then
  [[ -f policies.cedar ]] && POLICIES=policies.cedar
  [[ -z "$POLICIES" ]] && POLICIES=$(ls -1 *.cedar 2>/dev/null | head -1)
fi
TESTS="${TESTS:-}"
if [[ -z "$TESTS" ]]; then
  [[ -f cedartests.json ]] && TESTS=cedartests.json
  [[ -z "$TESTS" && -f tests.json ]] && TESTS=tests.json
fi
# Template-linked policies (from `cedar link`) live here; pass with -k when present.
LINKS="${LINKS:-}"
if [[ -z "$LINKS" ]]; then
  [[ -f cedartemplatelinks.json ]] && LINKS=cedartemplatelinks.json
  [[ -z "$LINKS" ]] && LINKS=$(ls -1 *.cedartemplatelinks.json 2>/dev/null | head -1)
fi

if [[ -z "$SCHEMA" || ! -f "$SCHEMA" ]]; then echo "FAIL: no schema file found (looked for *.cedarschema[.json])"; exit 1; fi
if [[ -z "$POLICIES" || ! -f "$POLICIES" ]]; then echo "FAIL: no policy file found (looked for policies.cedar / *.cedar)"; exit 1; fi

# JSON schema files end in .json -> tell the CLI
SCHEMA_FMT_ARGS=()
[[ "$SCHEMA" == *.json ]] && SCHEMA_FMT_ARGS=(--schema-format json)
# template-linked args, only when a links file is present
LINK_ARGS=()
[[ -n "$LINKS" && -f "$LINKS" ]] && LINK_ARGS=(-k "$LINKS")
# level validation, unless explicitly disabled
LEVEL="${LEVEL:-1}"
LEVEL_ARGS=()
[[ "$LEVEL" != none ]] && LEVEL_ARGS=(--level "$LEVEL")

echo "schema:   $SCHEMA"
echo "policies: $POLICIES"
echo "tests:    ${TESTS:-<none>}"
echo "links:    ${LINKS:-<none>}"
echo "level:    $LEVEL"
echo

# --- 1. validate ----------------------------------------------------------
echo "== cedar validate =="
if ! cedar validate --schema "$SCHEMA" ${SCHEMA_FMT_ARGS[@]+"${SCHEMA_FMT_ARGS[@]}"} --policies "$POLICIES" ${LINK_ARGS[@]+"${LINK_ARGS[@]}"} ${LEVEL_ARGS[@]+"${LEVEL_ARGS[@]}"}; then
  echo; echo "RESULT: FAIL (validation errors — fix the type errors above; 'requires level N' means a policy dereferences deeper than LEVEL=$LEVEL)"
  exit 1
fi

# --- 2. run-tests ---------------------------------------------------------
if [[ -n "$TESTS" && -f "$TESTS" ]]; then
  echo; echo "== cedar run-tests =="
  if ! cedar run-tests --schema "$SCHEMA" ${SCHEMA_FMT_ARGS[@]+"${SCHEMA_FMT_ARGS[@]}"} --policies "$POLICIES" ${LINK_ARGS[@]+"${LINK_ARGS[@]}"} --tests "$TESTS"; then
    echo; echo "RESULT: FAIL (one or more tests did not match expected decision/reason)"
    exit 1
  fi
else
  echo; echo "(no cedartests.json — validation only; add test cases to guard against regressions)"
fi

echo; echo "RESULT: PASS"
exit 0
