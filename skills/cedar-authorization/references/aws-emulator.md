# Checking a model against AVP and Cognito on the AWS Emulator

Read this when the model is meant to run on
[Amazon Verified Permissions](https://docs.aws.amazon.com/verifiedpermissions/)
(AVP), and especially when principals come from an Amazon Cognito user pool.
The [AWS Emulator](https://github.com/aws/aws-emulator) is a local program that
serves AWS API endpoints. Its account is `000000000000`, nothing leaves the
machine, and the AWS CLI and SDKs talk to it once a few environment variables
are set. That lets the skill run the project's own test suite through the real
AVP and Cognito APIs without an AWS account.

`cedar-check.sh` stays the gate on every edit. `avp-check.sh` is the
**deployment-parity check**: run it once the local gate is green, and again
whenever the schema, policies, or tests change in a way that matters for AVP.

## What it proves that the local CLI doesn't

- AVP accepts the schema (`PutSchema`) and every policy, template, and template
  link under **STRICT** validation, the AVP counterpart of `cedar validate`. A
  rejection prints the validator's reason (e.g. "`\"PhotoJudg\"` is not declared
  as a valid eid").
- `IsAuthorized` returns the same decision **and** the same determining policies
  (mapped back to `@id`s and link IDs) as `cedar run-tests`, for every test,
  using only that test's entity slice. A suite that passes here shows the
  application's entity fetch is enough for the real service.
- With `--token`: real Cognito users, real ID tokens, an identity source, and
  `IsAuthorizedWithToken`. This checks the claim mapping the schema assumes:
  the principal is `"<user pool ID>|<sub>"`, `cognito:groups` become parents of
  the group entity type, and claims become principal attributes.

AVP does **not** enforce validation levels, so the level-1 check stays in
`cedar-check.sh`.

## Running it

Needs `finch` or `docker`, the AWS CLI v2, `jq`, and `cedar`.

```bash
<skill-dir>/scripts/aws-emulator.sh start          # builds the image on first run, waits for health
<skill-dir>/scripts/avp-check.sh <project-dir>     # IsAuthorized replay -> RESULT: PASS/FAIL
<skill-dir>/scripts/avp-check.sh --token <project-dir>   # Cognito + IsAuthorizedWithToken
<skill-dir>/scripts/aws-emulator.sh stop
```

- `CONTAINER_CMD=finch|docker` picks the container tool (default: whichever is
  on PATH, finch first). `EMULATOR_PORT` (default `9297`) changes the port.
- The image is built from `assets/aws-emulator/Dockerfile` (Amazon Linux 2023 +
  the emulator RPM for the host architecture). `aws-emulator.sh build` rebuilds it.
- The port is published on **127.0.0.1 only**. The emulator binds 0.0.0.0
  *inside* the container (needed for port publishing) and logs a warning about
  it; that's expected and doesn't expose it beyond loopback.
- The emulator writes its credentials, config, and CA certificate to
  `~/.aws/emulator/<port>/`. To use the AWS CLI against it yourself:
  `eval "$(<skill-dir>/scripts/aws-emulator.sh env)"`. That sets
  `AWS_ENDPOINT_URL`, points `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE`
  at those files, and unsets `AWS_PROFILE` and any key variables.
- The emulator sends usage telemetry by default; set `EMULATOR_TELEMETRY=off`
  before `start` to opt out.

**Safety.** `avp-check.sh` loads the emulator environment itself when
`AWS_ENDPOINT_URL` is unset, and it refuses any endpoint that isn't
`127.0.0.1`/`localhost` unless `AVP_ALLOW_NON_LOCAL=1`. So a missing variable
can't create policy stores or user pools in a real account. It deletes
everything it created on exit (`AVP_KEEP=1` keeps it for inspection with the
AWS CLI). Don't set `AVP_ALLOW_NON_LOCAL` on your own initiative. Pointing it at
a real account creates resources there, so leave that to the user.

## How the replay maps a test onto AVP

| `cedartests.json` | AVP request |
| --- | --- |
| `request.principal` / `resource` (`Type::"id"`) | `{entityType, entityId}` |
| `request.action` | `{actionType: "<Ns>::Action", actionId}` |
| `request.context` | `context.cedarJson` |
| `entities` | `entities.cedarJson` |
| `decision`, `reason`, `num_errors` | `decision`, `determiningPolicies` (policy IDs → `@id`/`link_id`), `errors` |

Static policies go up one per `@id` (split with `cedar translate-policy`),
templates through `CreatePolicyTemplate`, and each `cedartemplatelinks.json`
entry as a template-linked policy. So the `@id`/`link_id` names in `reason`
have to be unique, and they already are if the gate passes.

## `--token`: building the Cognito side from the tests

The test suite already says who each principal is: its slice entity has the
groups (parents) and claims (attributes). `--token` turns that into identity
provider data:

1. Requires Cognito-style IDs: every test principal is one entity type, with IDs
   `"<prefix>|<name>"` sharing one prefix (e.g. `us-east-1_EXAMPLE`). Model the
   sample world that way from the start; `references/identity-sources.md`
   explains why.
2. Creates a user pool (with a `custom:` attribute for each `custom:*` claim the
   principals carry), an app client, one Cognito group per group entity
   (`<prefix>|editors` → group `editors`), and one user per principal, in its
   groups, with its attributes.
3. Rewrites IDs everywhere (policies, links, tests): `"<prefix>|<name>"` → the
   real `"<poolId>|<sub>"`, and any other `"<prefix>|"` → `"<poolId>|"`. So
   `resource.owner == principal` and group scopes line up with what the token
   produces.
4. Adds an identity source (principal type = the tests' principal type, group
   type = the principals' group parents), then calls `IsAuthorizedWithToken`
   with each user's ID token. The principal and group entities are dropped from
   the request's entities, because with a token they come from the token.

Constraints that follow from Cognito, and how they show up:

- **One identity-provider profile per user.** A principal must have the same
  attributes and parents in every test. To test "the same user without the
  department claim", use a second user. Otherwise the script fails and names
  the principal.
- **Only claims Cognito can carry.** Supported: string standard attributes
  (`email`, `name`, `given_name`, `phone_number`, …), string `custom:*`,
  `cognito:username`, and `email_verified`/`phone_number_verified` booleans. A
  principal with any other attribute (a `Set`, a `Long`, an entity reference)
  makes its tests **SKIP**. In production that data can't come from the ID
  token either. It would need `IsAuthorized` with an entity slice you build.
- **Each expected claim must actually be in the minted token.** The script
  decodes every ID token and SKIPs a test whose principal attribute is missing
  or different, with the claim name. A SKIP is "not verified on AVP", not a
  pass. Report SKIPs to the user, and don't count them as coverage.
- ID tokens only. Access-token mode (claims under `context.token`) isn't
  automated.

## Emulator behavior observed (aws-emulator LTS, November 2026)

Verified by running the bundled examples. This is **emulator** behavior. It's
good evidence for the API shapes, but it doesn't prove the managed service
behaves the same, so re-check anything decision-critical in a real dev account.

| Area | Works |
| --- | --- |
| AVP | `CreatePolicyStore` (STRICT), `PutSchema` incl. enumerated entity types, `CreatePolicy` (static, template-linked), `CreatePolicyTemplate`, `IsAuthorized`, `entities.cedarJson`, `context.cedarJson`, `determiningPolicies`, `DeletePolicyStore` |
| STRICT validation | rejects unknown attributes and undeclared enum values, with the validator message in `fieldList` |
| Cognito | `CreateUserPool` with custom attributes, `CreateUserPoolClient`, `CreateGroup`, `AdminCreateUser`, `AdminSetUserPassword`, `AdminAddUserToGroup`, `AdminInitiateAuth` (`ADMIN_USER_PASSWORD_AUTH`) → ES256-signed ID and access tokens, with `cognito:groups` in both |
| Token authz | `CreateIdentitySource` (Cognito), `IsAuthorizedWithToken`, `BatchIsAuthorizedWithToken`. Principal ID is `"<poolId>\|<sub>"`, groups map to `"<poolId>\|<group>"` parents, ID-token claims become principal attributes, and a tampered token is rejected |

Gaps:

- **ID tokens omit `custom:*` and `email_verified` claims**, even when the user
  has them and the app client's read attributes include them. Tests whose
  principal carries these claims SKIP under `--token`. Verify those rules with
  the local CLI and the plain `IsAuthorized` replay, and say so in the hand-off.
- `access` tokens carry `scope` = `aws.cognito.signin.user.admin` only. There are
  no resource-server scopes to test `context.token.scope` policies with.
