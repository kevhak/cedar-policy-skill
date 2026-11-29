#!/usr/bin/env bash
# avp-check.sh — replay a Cedar project's test suite (cedartests.json) against
# Amazon Verified Permissions (AVP), by default on the local AWS Emulator, and
# report one PASS/FAIL. Run it after cedar-check.sh passes, when the model is
# meant to be deployed to AVP.
#
# What it proves beyond cedar-check.sh: AVP accepts the schema and every policy,
# template, and link under STRICT validation, and returns the same decision and
# determining policies as the local `cedar` CLI for every test.
#
# Usage:
#   avp-check.sh [PROJECT_DIR]           # IsAuthorized with each test's entity slice
#   avp-check.sh --token [PROJECT_DIR]   # Cognito ID tokens + IsAuthorizedWithToken
#
# --token mode creates a Cognito user pool, one group per group entity, and one
# user per test principal (groups from the principal's parents, claims from its
# attributes), attaches the pool to the policy store as an identity source, and
# authorizes each test with that user's ID token. The principal and its groups
# then come from the token, not from the test's entities. Tests must use
# Cognito-style IDs ("<prefix>|<sub>", e.g. "us-east-1_EXAMPLE|alice"); the
# prefix and each user's ID are rewritten to the real pool ID and Cognito `sub`.
# A test whose principal has an attribute Cognito can't carry (not a string
# standard attribute, `custom:*`, `cognito:username`, or a *_verified Bool), or
# whose minted token lacks an expected claim, is SKIPPED with the reason.
#
# Looks for the same files as cedar-check.sh (SCHEMA, POLICIES, TESTS, LINKS env
# overrides). Needs the `aws` CLI v2, `jq`, and `cedar`.
#
# Safety: if AWS_ENDPOINT_URL is unset, the AWS Emulator environment from
# aws-emulator.sh is loaded. The script refuses any non-local endpoint unless
# AVP_ALLOW_NON_LOCAL=1, so it can't create resources in a real account by
# accident. Everything it creates is deleted on exit (AVP_KEEP=1 keeps it).
#
# Exit: 0 if every non-skipped test matches and at least one ran; 1 otherwise.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
MODE=plain
if [[ "${1:-}" == --token ]]; then MODE=token; shift; fi
DIR="${1:-.}"
cd "$DIR" || { echo "FAIL: cannot cd to $DIR"; exit 1; }
for t in aws jq cedar; do command -v "$t" >/dev/null || { echo "FAIL: $t is required"; exit 1; }; done

# --- locate files (same rules as cedar-check.sh) ---------------------------
SCHEMA="${SCHEMA:-$(ls -1 *.cedarschema 2>/dev/null | head -1)}"
[[ -z "$SCHEMA" ]] && SCHEMA=$(ls -1 *.cedarschema.json 2>/dev/null | head -1)
POLICIES="${POLICIES:-}"
[[ -z "$POLICIES" && -f policies.cedar ]] && POLICIES=policies.cedar
[[ -z "$POLICIES" ]] && POLICIES=$(ls -1 *.cedar 2>/dev/null | head -1)
TESTS="${TESTS:-cedartests.json}"
LINKS="${LINKS:-cedartemplatelinks.json}"
[[ -f "$SCHEMA" ]]   || { echo "FAIL: no schema file found"; exit 1; }
[[ -f "$POLICIES" ]] || { echo "FAIL: no policy file found"; exit 1; }
[[ -f "$TESTS" ]]    || { echo "FAIL: no $TESTS to replay"; exit 1; }

# --- endpoint: emulator by default, never real AWS by accident -------------
if [[ -z "${AWS_ENDPOINT_URL:-}" && -z "${AWS_ENDPOINT_URL_VERIFIEDPERMISSIONS:-}" ]]; then
  eval "$("$HERE/aws-emulator.sh" env)"
fi
ENDPOINT=${AWS_ENDPOINT_URL_VERIFIEDPERMISSIONS:-${AWS_ENDPOINT_URL:-}}
case "$ENDPOINT" in
  http://127.0.0.1:*|https://127.0.0.1:*|http://localhost:*|https://localhost:*) ;;
  *) if [[ "${AVP_ALLOW_NON_LOCAL:-}" != 1 ]]; then
       echo "FAIL: endpoint '${ENDPOINT:-<AWS default>}' is not local. Start the emulator"
       echo "      ($HERE/aws-emulator.sh start) or set AVP_ALLOW_NON_LOCAL=1 on purpose."
       exit 1
     fi ;;
esac
if ! aws sts get-caller-identity >/dev/null 2>&1; then
  echo "FAIL: no AWS API at ${ENDPOINT:-<AWS default>} — run: $HERE/aws-emulator.sh start"
  exit 1
fi

echo "schema:   $SCHEMA"
echo "policies: $POLICIES"
echo "tests:    $TESTS"
echo "links:    $([[ -f "$LINKS" ]] && echo "$LINKS" || echo '<none>')"
echo "mode:     $([[ $MODE == token ]] && echo 'IsAuthorizedWithToken (Cognito ID tokens)' || echo IsAuthorized)"
echo "endpoint: $ENDPOINT"
echo

TMP=$(mktemp -d)
POLICY_STORE_ID="" POOL_ID=""
cleanup() {
  if [[ "${AVP_KEEP:-}" == 1 ]]; then
    [[ -n "$POLICY_STORE_ID" ]] && echo "kept policy store $POLICY_STORE_ID"
    [[ -n "$POOL_ID" ]] && echo "kept user pool $POOL_ID"
  else
    [[ -n "$POLICY_STORE_ID" ]] && aws verifiedpermissions delete-policy-store --policy-store-id "$POLICY_STORE_ID" >/dev/null 2>&1
    [[ -n "$POOL_ID" ]] && aws cognito-idp delete-user-pool --user-pool-id "$POOL_ID" >/dev/null 2>&1
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT
die() { echo "FAIL: $*"; echo; echo "RESULT: FAIL"; exit 1; }

# jq helpers: parse a Cedar EUID string  Type::"id"  into its parts.
JQ_DEFS='def euid: capture("^(?<type>.+)::\"(?<id>(?:[^\"\\\\]|\\\\.)*)\"$") | .id |= ("\"" + . + "\"" | fromjson);
         def avp_ent: euid | {entityType: .type, entityId: .id};'

POLICY_JSON=$(cedar translate-policy --direction cedar-to-json -p "$POLICIES") || die "cedar translate-policy failed"
TESTS_JSON=$(jq -c . "$TESTS") || die "$TESTS is not valid JSON"
LINKS_JSON='[]'
[[ -f "$LINKS" ]] && LINKS_JSON=$(jq -c . "$LINKS")

# --- token mode: Cognito pool, groups, users; rewrite IDs ------------------
if [[ $MODE == token ]]; then
  PINFO=$(jq -c "$JQ_DEFS"'
    [.[].request.principal | euid] as $ps
    | ($ps | map(.type) | unique) as $types
    | ($ps | map(.id | capture("^(?<p>[^|]+)\\|").p) | unique) as $prefixes
    | {types: $types, prefixes: $prefixes,
       bad: ([$ps[] | select(.id | test("\\|") | not) | .id] | unique)}' <<<"$TESTS_JSON")
  [[ $(jq '.types|length' <<<"$PINFO") == 1 ]] || die "--token needs one principal type across tests, found $(jq -c .types <<<"$PINFO")"
  [[ $(jq '.bad|length' <<<"$PINFO") == 0 ]] || die "--token needs Cognito-style principal IDs \"<prefix>|<sub>\"; found $(jq -c .bad <<<"$PINFO")"
  [[ $(jq '.prefixes|length' <<<"$PINFO") == 1 ]] || die "--token needs one ID prefix, found $(jq -c .prefixes <<<"$PINFO")"
  PTYPE=$(jq -r '.types[0]' <<<"$PINFO")
  PREFIX=$(jq -r '.prefixes[0]' <<<"$PINFO")

  # One entry per principal: its slice entity (must be the same in every test).
  USERS=$(jq -c --arg pt "$PTYPE" "$JQ_DEFS"'
    [ .[] | (.request.principal | euid) as $p
      | {id: $p.id,
         ent: (first((.entities // [])[] | select(.uid.type == $pt and .uid.id == $p.id)
                     | {attrs: (.attrs // {}), parents: ((.parents // []) | sort)})
               // {attrs: {}, parents: []})} ]
    | group_by(.id)
    | map({id: .[0].id, variants: (map(.ent) | unique), ent: .[0].ent})' <<<"$TESTS_JSON") \
    || die "cannot read principals from $TESTS"
  INCONSISTENT=$(jq -c '[.[] | select(.variants|length > 1) | .id]' <<<"$USERS")
  [[ "$INCONSISTENT" == "[]" ]] || die "--token needs each principal to have the same attributes and parents in every test (one IdP profile per user); differs for $INCONSISTENT"
  GTYPE=$(jq -r --arg pre "$PREFIX|" '[.[].ent.parents[] | select(.id | startswith($pre)) | .type] | unique | if length > 1 then "MULTI" else (.[0] // "") end' <<<"$USERS")
  [[ "$GTYPE" == MULTI ]] && die "--token: principals' Cognito groups must be one entity type"

  # Which attributes Cognito can carry as ID-token claims.
  STD='["name","given_name","family_name","middle_name","nickname","preferred_username","profile","picture","website","email","gender","birthdate","zoneinfo","locale","phone_number"]'
  USERS=$(jq -c --argjson std "$STD" '
    map(. + {unsupported: [.ent.attrs | to_entries[]
        | select(
            ((.key | IN($std[])) and (.value | type) == "string")
            or ((.key | startswith("custom:")) and (.value | type) == "string")
            or (.key == "cognito:username" and (.value | type) == "string")
            or ((.key | IN("email_verified","phone_number_verified")) and (.value | type) == "boolean")
            | not) | .key]})' <<<"$USERS")
  CUSTOM=$(jq -r '[.[].ent.attrs | keys[] | select(startswith("custom:")) | ltrimstr("custom:")] | unique | .[]' <<<"$USERS")

  echo "== Cognito user pool =="
  SCHEMA_ARGS=()
  for c in $CUSTOM; do SCHEMA_ARGS+=("Name=$c,AttributeDataType=String,Mutable=true"); done
  POOL_ID=$(aws cognito-idp create-user-pool --pool-name "avp-check-$(date +%s)" \
      ${SCHEMA_ARGS[@]+--schema "${SCHEMA_ARGS[@]}"} --query UserPool.Id --output text 2>&1) || die "create-user-pool: $POOL_ID"
  CLIENT_ID=$(aws cognito-idp create-user-pool-client --user-pool-id "$POOL_ID" --client-name avp-check \
      --explicit-auth-flows ALLOW_ADMIN_USER_PASSWORD_AUTH ALLOW_REFRESH_TOKEN_AUTH \
      --query UserPoolClient.ClientId --output text 2>&1) || die "create-user-pool-client: $CLIENT_ID"
  echo "user pool $POOL_ID, client $CLIENT_ID (rewriting ID prefix $PREFIX -> $POOL_ID)"

  for g in $(jq -r --arg pre "$PREFIX|" '[.[].ent.parents[] | select(.id | startswith($pre)) | .id | ltrimstr($pre)] | unique | .[]' <<<"$USERS"); do
    out=$(aws cognito-idp create-group --user-pool-id "$POOL_ID" --group-name "$g" 2>&1) || die "create-group $g: $out"
  done

  # Create each user, record its sub, and mint an ID token.
  IDMAP='{}'
  : > "$TMP/users.jsonl"
  while IFS= read -r u; do
    id=$(jq -r .id <<<"$u")
    name=${id#"$PREFIX|"}
    uname=$(jq -r --arg n "$name" '.ent.attrs["cognito:username"] // $n' <<<"$u")
    pw="Aa1!$(LC_ALL=C tr -dc 'a-zA-Z0-9' </dev/urandom | head -c 20)"
    ATTR_ARGS=()
    while IFS= read -r kv; do [[ -n "$kv" ]] && ATTR_ARGS+=("$kv"); done < <(jq -r --argjson std "$STD" '
      .ent.attrs | to_entries[]
      | select(((.key | IN($std[])) or (.key | startswith("custom:"))) and (.value | type) == "string"
               or ((.key | IN("email_verified","phone_number_verified")) and (.value | type) == "boolean"))
      | "Name=\(.key),Value=\(.value | tostring)"' <<<"$u")
    out=$(aws cognito-idp admin-create-user --user-pool-id "$POOL_ID" --username "$uname" --message-action SUPPRESS \
        ${ATTR_ARGS[@]+--user-attributes "${ATTR_ARGS[@]}"} 2>&1) || die "admin-create-user $uname: $out"
    out=$(aws cognito-idp admin-set-user-password --user-pool-id "$POOL_ID" --username "$uname" --password "$pw" --permanent 2>&1) \
      || die "admin-set-user-password $uname: $out"
    for g in $(jq -r --arg pre "$PREFIX|" '.ent.parents[] | select(.id | startswith($pre)) | .id | ltrimstr($pre)' <<<"$u"); do
      out=$(aws cognito-idp admin-add-user-to-group --user-pool-id "$POOL_ID" --username "$uname" --group-name "$g" 2>&1) \
        || die "admin-add-user-to-group $uname $g: $out"
    done
    sub=$(aws cognito-idp admin-get-user --user-pool-id "$POOL_ID" --username "$uname" \
        --query "UserAttributes[?Name=='sub'].Value | [0]" --output text 2>&1) || die "admin-get-user $uname: $sub"
    tok=$(aws cognito-idp admin-initiate-auth --user-pool-id "$POOL_ID" --client-id "$CLIENT_ID" \
        --auth-flow ADMIN_USER_PASSWORD_AUTH --auth-parameters "USERNAME=$uname,PASSWORD=$pw" \
        --query AuthenticationResult.IdToken --output text 2>&1) || die "admin-initiate-auth $uname: $tok"
    claims=$(jq -Rc 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson' <<<"$tok") || die "cannot decode ID token for $uname"
    IDMAP=$(jq -c --arg k "$id" --arg v "$POOL_ID|$sub" '. + {($k): $v}' <<<"$IDMAP")
    jq -c --arg tok "$tok" --argjson claims "$claims" '. + {token: $tok, claims: $claims}' <<<"$u" >> "$TMP/users.jsonl"
    echo "user $uname: sub $sub, groups $(jq -c '."cognito:groups" // []' <<<"$claims")"
  done < <(jq -c '.[]' <<<"$USERS")
  USERS=$(jq -sc . "$TMP/users.jsonl")

  # Rewrite "<prefix>|<name>" to the real "<pool>|<sub>", then any remaining
  # "<prefix>|" (group IDs) to "<pool>|", in every string of policies, links, tests.
  JQ_RW='def rw: walk(if type == "string" then
             (. as $s | $map[$s] // (reduce ($map | to_entries[]) as $e ($s; split("\"" + $e.key + "\"") | join("\"" + $e.value + "\"")))
              | split($pre + "|") | join($pool + "|"))
           else . end);'
  POLICY_JSON=$(jq -c --argjson map "$IDMAP" --arg pre "$PREFIX" --arg pool "$POOL_ID" "$JQ_RW rw" <<<"$POLICY_JSON")
  LINKS_JSON=$(jq -c --argjson map "$IDMAP" --arg pre "$PREFIX" --arg pool "$POOL_ID" "$JQ_RW rw" <<<"$LINKS_JSON")
  TESTS_JSON=$(jq -c --argjson map "$IDMAP" --arg pre "$PREFIX" --arg pool "$POOL_ID" "$JQ_RW rw" <<<"$TESTS_JSON")
  USERS=$(jq -c --argjson map "$IDMAP" 'map(.id = $map[.id])' <<<"$USERS")
  echo
fi

# --- policy store, schema, policies, templates, links ----------------------
echo "== AVP policy store (STRICT validation) =="
POLICY_STORE_ID=$(aws verifiedpermissions create-policy-store --validation-settings mode=STRICT \
    --description "cedar-authorization avp-check $(date -u +%FT%TZ)" --query policyStoreId --output text 2>&1) \
  || die "create-policy-store: $POLICY_STORE_ID"
echo "policy store $POLICY_STORE_ID"

if [[ "$SCHEMA" == *.json ]]; then SCHEMA_JSON=$(jq -c . "$SCHEMA") || die "$SCHEMA is not valid JSON"
else SCHEMA_JSON=$(cedar translate-schema --direction cedar-to-json -s "$SCHEMA" 2>&1) || die "translate-schema: $SCHEMA_JSON"; fi
out=$(aws verifiedpermissions put-schema --policy-store-id "$POLICY_STORE_ID" \
    --definition "$(jq -n --arg s "$SCHEMA_JSON" '{cedarJson: $s}')" 2>&1) || die "put-schema: $out"
echo "schema accepted"

: > "$TMP/names.tsv"   # AVP policy ID <TAB> Cedar @id / link_id
avp_err() { jq -r '[(.message // .Message // empty)] + [(.fieldList // [])[].message] | join(": ")' <<<"$1" 2>/dev/null | grep . ; }
create_static() { # id cedar-text
  local res
  res=$(aws verifiedpermissions create-policy --policy-store-id "$POLICY_STORE_ID" --cli-error-format json \
      --definition "$(jq -n --arg d "$1" --arg s "$2" '{static: {description: $d, statement: $s}}')" 2>&1) \
    || { echo "  REJECTED $1: $(avp_err "$res" || echo "$res")"; return 1; }
  printf '%s\t%s\n' "$(jq -r .policyId <<<"$res")" "$1" >> "$TMP/names.tsv"
}
REJECTED=0
for pid in $(jq -r '(.staticPolicies // {}) | keys_unsorted[]' <<<"$POLICY_JSON"); do
  text=$(jq --arg id "$pid" '.staticPolicies[$id]' <<<"$POLICY_JSON" | cedar translate-policy --direction json-to-cedar 2>&1)
  create_static "$pid" "$text" || REJECTED=$((REJECTED+1))
done
TEMPLATE_IDS='{}'
for tid in $(jq -r '(.templates // {}) | keys_unsorted[]' <<<"$POLICY_JSON"); do
  text=$(jq --arg id "$tid" '.templates[$id]' <<<"$POLICY_JSON" | cedar translate-policy --direction json-to-cedar 2>&1)
  res=$(aws verifiedpermissions create-policy-template --policy-store-id "$POLICY_STORE_ID" --cli-error-format json \
      --description "$tid" --statement "$text" 2>&1) \
    || { echo "  REJECTED template $tid: $(avp_err "$res" || echo "$res")"; REJECTED=$((REJECTED+1)); continue; }
  TEMPLATE_IDS=$(jq -c --arg k "$tid" --arg v "$(jq -r .policyTemplateId <<<"$res")" '. + {($k): $v}' <<<"$TEMPLATE_IDS")
done
while IFS= read -r link; do
  [[ -z "$link" ]] && continue
  lid=$(jq -r .link_id <<<"$link")
  def=$(jq -c --argjson tids "$TEMPLATE_IDS" "$JQ_DEFS"'
    {templateLinked: ({policyTemplateId: ($tids[.template_id] // "MISSING")}
      + (if .args["?principal"] then {principal: (.args["?principal"] | avp_ent)} else {} end)
      + (if .args["?resource"]  then {resource:  (.args["?resource"]  | avp_ent)} else {} end))}' <<<"$link")
  res=$(aws verifiedpermissions create-policy --policy-store-id "$POLICY_STORE_ID" --cli-error-format json --definition "$def" 2>&1) \
    || { echo "  REJECTED link $lid: $(avp_err "$res" || echo "$res")"; REJECTED=$((REJECTED+1)); continue; }
  printf '%s\t%s\n' "$(jq -r .policyId <<<"$res")" "$lid" >> "$TMP/names.tsv"
done < <(jq -c '.[]' <<<"$LINKS_JSON")
NAMES=$(jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add // {}' < "$TMP/names.tsv")
echo "created $(jq length <<<"$NAMES") policies/links and $(jq length <<<"$TEMPLATE_IDS") templates"
[[ $REJECTED -gt 0 ]] && die "$REJECTED policies/templates/links rejected by AVP STRICT validation (see above)"

if [[ $MODE == token ]]; then
  IS_CFG=$(jq -n --arg arn "arn:aws:cognito-idp:${AWS_REGION:-us-east-1}:$(aws sts get-caller-identity --query Account --output text):userpool/$POOL_ID" \
      --arg c "$CLIENT_ID" --arg g "$GTYPE" \
      '{cognitoUserPoolConfiguration: ({userPoolArn: $arn, clientIds: [$c]} + (if $g != "" then {groupConfiguration: {groupEntityType: $g}} else {} end))}')
  out=$(aws verifiedpermissions create-identity-source --policy-store-id "$POLICY_STORE_ID" \
      --principal-entity-type "$PTYPE" --configuration "$IS_CFG" 2>&1) || die "create-identity-source: $out"
  echo "identity source: $POOL_ID -> principal $PTYPE${GTYPE:+, groups $GTYPE}"
fi
echo

# --- replay the tests -----------------------------------------------------
echo "== replay $TESTS =="
PASS=0 FAILS=0 SKIPS=0
N=$(jq length <<<"$TESTS_JSON")
for ((i = 0; i < N; i++)); do
  t=$(jq -c ".[$i]" <<<"$TESTS_JSON")
  name=$(jq -r .name <<<"$t")
  if [[ $MODE == token ]]; then
    pid=$(jq -r "$JQ_DEFS"'.request.principal | euid | .id' <<<"$t")
    u=$(jq -c --arg id "$pid" '.[] | select(.id == $id)' <<<"$USERS")
    why=$(jq -r 'if (.unsupported | length) > 0
                 then "principal attribute(s) Cognito cannot carry: \(.unsupported | join(", "))" else "" end' <<<"$u")
    missing=$(jq -r '.claims as $c | [.ent.attrs | to_entries[] | select($c[.key] != .value) | .key] | join(", ")' <<<"$u")
    [[ -z "$why" && -n "$missing" ]] && why="ID token lacks expected claim(s): $missing (the IdP did not emit them)"
    if [[ -n "$why" ]]; then echo "SKIP  $name — $why"; SKIPS=$((SKIPS+1)); continue; fi
    req=$(jq -c --arg ps "$POLICY_STORE_ID" --arg tok "$(jq -r .token <<<"$u")" --arg pt "$PTYPE" --arg gt "$GTYPE" "$JQ_DEFS"'
      { policyStoreId: $ps, identityToken: $tok,
        action: (.request.action | euid | {actionType: .type, actionId: .id}),
        resource: (.request.resource | avp_ent),
        context: {cedarJson: ((.request.context // {}) | tojson)},
        entities: {cedarJson: ([(.entities // [])[] | select(.uid.type != $pt and .uid.type != $gt)] | tojson)} }' <<<"$t")
    op=is-authorized-with-token
  else
    req=$(jq -c --arg ps "$POLICY_STORE_ID" "$JQ_DEFS"'
      { policyStoreId: $ps,
        principal: (.request.principal | avp_ent),
        action: (.request.action | euid | {actionType: .type, actionId: .id}),
        resource: (.request.resource | avp_ent),
        context: {cedarJson: ((.request.context // {}) | tojson)},
        entities: {cedarJson: ((.entities // []) | tojson)} }' <<<"$t")
    op=is-authorized
  fi
  printf '%s' "$req" > "$TMP/req.json"
  res=$(aws verifiedpermissions "$op" --cli-input-json "file://$TMP/req.json" --cli-error-format json 2>&1) || {
    echo "FAIL  $name — $op error: $(avp_err "$res" || echo "$res")"; FAILS=$((FAILS+1)); continue; }
  verdict=$(jq -r --argjson t "$t" --argjson names "$NAMES" '
    ([.determiningPolicies[].policyId | $names[.] // .] | sort) as $got
    | (($t.reason // []) | sort) as $want
    | if (.decision | ascii_downcase) != ($t.decision | ascii_downcase) or $got != $want
           or (.errors | length) != ($t.num_errors // 0)
      then "expected \($t.decision | ascii_upcase) \($want), errors \($t.num_errors // 0); AVP \(.decision) \($got), errors \(.errors | length)\(if (.errors | length) > 0 then " " + (.errors | map(.errorDescription) | tostring) else "" end)"
      else "" end' <<<"$res")
  if [[ -z "$verdict" ]]; then echo "PASS  $name"; PASS=$((PASS+1))
  else echo "FAIL  $name — $verdict"; FAILS=$((FAILS+1)); fi
done

echo
echo "$PASS passed, $FAILS failed, $SKIPS skipped (of $N)"
if [[ $FAILS -eq 0 && $PASS -gt 0 ]]; then
  echo "RESULT: PASS$([[ $SKIPS -gt 0 ]] && echo " ($SKIPS skipped — not verified on AVP)")"; exit 0
fi
echo "RESULT: FAIL"; exit 1
