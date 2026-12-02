---
name: cedar-authorization
description: >-
  Design, edit, validate, and test authorization models in the Cedar policy
  language using the local `cedar` CLI. Use this whenever the user builds or
  changes access-control / permissions rules with Cedar — editing a schema
  (.cedarschema), policies (.cedar), entities, or templates; turning
  plain-English rules ("owners can edit their own docs") into a Cedar model;
  capturing authorization requirements as EARS "shall" statements or access
  stories; deciding whether a role is a group in the entity hierarchy, an
  enumerated entity type, or an attribute; mapping
  OIDC / Amazon Cognito JWT claims onto a schema; running `cedar validate`,
  `cedar authorize`, or `cedar run-tests`; keeping policies at a low
  `cedar validate --level` so the entity store does less fetching; reviewing a
  generated model against its requirements; or debugging an unexpected ALLOW or
  DENY. Also trigger on Cedar policies, RBAC/ABAC modeling with Cedar, AWS
  Verified Permissions policy stores, identity sources, or
  IsAuthorized/IsAuthorizedWithToken; testing Cedar policies with Cognito
  users and JWTs; the AWS Emulator; `.cedar`/`.cedarschema` files; or the
  `cedar` CLI — even if the user doesn't name the tool. Prefer this over
  writing Cedar from memory: it verifies every change against the real CLI,
  and against AVP and Cognito on the local AWS Emulator when the model
  targets AWS.
license: Apache-2.0
compatibility: Requires the `cedar` CLI 4.x (cargo install cedar-policy-cli); enumerated entity types need 4.4+. The optional AVP/Cognito parity check needs finch or docker, the AWS CLI v2, and jq.
metadata:
  author: kevhak
  version: "0.10.0"
---

# Cedar Authorization

Help the user design an authorization model in the Cedar policy language, and
keep it correct by running the `cedar` CLI after **every** change. The core
promise of this skill: you never leave a schema or policy edit unverified — each
change is immediately type-checked (`cedar validate`) and re-tested
(`cedar run-tests`), so the model and the user's stated intent stay in sync.

## Prerequisites

Confirm the CLI is present: `cedar --version` (expect 4.x). If missing, install
it one of these ways (there is no official Homebrew formula):

- **Prebuilt binary via installer script** (no Rust toolchain needed) — from the
  [release page](https://github.com/cedar-policy/cedar/releases):
  ```
  curl --proto '=https' --tlsv1.2 -LsSf https://github.com/cedar-policy/cedar/releases/latest/download/cedar-policy-cli-installer.sh | sh
  ```
  Windows PowerShell: `irm https://github.com/cedar-policy/cedar/releases/latest/download/cedar-policy-cli-installer.ps1 | iex`.
  Or download the platform archive directly (e.g.
  `cedar-policy-cli-aarch64-apple-darwin.tar.xz`).
- **From source** (needs a Rust toolchain): `cargo install cedar-policy-cli`.

Don't proceed without it — the whole point is to verify against the real engine.

## The loop (do this on every change)

1. **Capture the requirement** as an EARS "shall" statement in `EARS.md`, with a
   stable ID. Implementation-neutral: no entity types, no Cedar. See
   Requirements below and `references/requirements.md`.
2. **Understand the rule** in PARC terms — principal, action, resource, context.
   For a new model, follow the method at the top of `references/modeling.md`:
   personas → groups, resource types and containers → actions, hierarchy vs.
   attribute, then discretionary vs. rule-based for each statement. Ask the user
   only what you genuinely can't infer; come with a proposed model, not a blank
   questionnaire.
3. **Edit** the schema and/or policies in human-readable syntax
   (`*.cedarschema`, `*.cedar`). Constrain each policy's scope with `is` (and
   `in`) rather than leaving `principal`/`resource` bare — e.g.
   `permit (principal is App::User, action, resource is App::Doc)` — so the
   policy states the types it targets and the validator can catch misuse. Keep
   each policy at **validation level 1** — reading attributes of the principal,
   resource, and context, never *through* them (see Validation levels below).
   Then normalize formatting: `cedar format --policies policies.cedar --write`.
   Syntax details: `references/syntax.md`.
4. **Check** — run the gate and read the result:
   ```
   scripts/cedar-check.sh <project-dir>
   ```
   It runs `cedar validate --level 1` then `cedar run-tests` and prints one
   `RESULT: PASS` or `RESULT: FAIL`. Fix any failure before moving on — a
   validation error means the policy is malformed, references something not in
   the schema, or (`requires level 2`) reads deeper than the entity slice; a test
   failure means the model no longer matches intent.
5. **Add/adjust tests** for the rule you just changed, naming each one after the
   requirement it verifies (`"AR-4: …"`; see Testing below), then re-run the gate.
6. **Update `STORIES.md`** so the human-readable spec matches the tests (see
   Access stories below), then run `scripts/cedar-review.sh <project-dir>` and
   fix any traceability `ERROR` it reports.
7. **If the model targets AWS Verified Permissions**, replay the suite on AVP
   (and, with Cognito principals, through real tokens) on the local AWS
   Emulator. See Checking against AVP below. Do it at milestones, not on every
   keystroke.
8. **Hand off**: show the user the passing gate, what changed, and the exact
   commands to re-run it themselves (see Reviewing the model below).

Never report a change as done without a green gate. If the user asks for a
one-off "what would happen if…", use `cedar authorize` directly (step below) and
then offer to capture it as a permanent test.

## Project layout

Author projects in this layout so the gate script and commands find everything:

```
<project>/
├── EARS.md                    # requirements as "shall" statements (authored first)
├── <name>.cedarschema         # entity types, attributes, hierarchy, actions
├── policies.cedar             # the permit/forbid policies (name each with @id)
├── cedarentities.json         # the "world": users, groups, resources + parents
├── cedartests.json            # cedar run-tests cases — the executable spec
├── cedartemplatelinks.json    # OPTIONAL: template-linked policies (cedar link)
├── STORIES.md                 # human-readable access spec, mirrors cedartests.json
└── REVIEW.md                  # GENERATED by scripts/cedar-review.sh; never hand-edited
```

The bundled `assets/example-project/` is a complete, working PhotoApp model in
exactly this shape — copy it to start. It exercises the full range: group RBAC, a
role as an enumerated entity type, owner/subject/label ABAC, a `forbid` that wins
over a grant, context (`judgingSession`), and a **template** with links. It
validates at level 1, and each test carries only its level-1 slice.
`cedartemplatelinks.json` only appears when the model uses templates (see
`references/modeling.md`); the gate script passes it automatically when present.
`assets/example-cognito-project/` (DocShare) is the same shape for principals
that come from a Cognito user pool. It has pool-prefixed IDs, `cognito:groups`
as parents, and a `custom:` claim, and it passes `avp-check.sh --token`.
Don't use `cedar new`: it emits a *JSON* schema and placeholder names, which
fights the human-readable workflow.

**Wrap the model in a namespace.** Real applications qualify their types under a
namespace (e.g. `namespace PhotoApp { entity User; action view … }`), so entities
become `PhotoApp::User::"JaneDoe"` and actions `PhotoApp::Action::"view"`. Default
to this — it mirrors how Cedar is used in production and keeps types from
colliding. Pick a namespace from the app's domain (DocMgmt, Expenses, PhotoApp).

**Name the entities file `cedarentities.json`** (and the tests `cedartests.json`).
These exact names let the Cedar VS Code extension and other tooling auto-detect
the files, so stick to them rather than `entities.json`/`tests.json`.

**Build a real sample world.** `cedarentities.json` should hold a small but
*meaningful* set of entities — named users in named groups, a couple of resources
with realistic attributes and parent links — not one-off placeholders. A good
sample world makes `cedar authorize` probes and the stories below concrete and
lets a reader understand the model at a glance.

## Requirements first (`EARS.md`)

Before modeling, write down what the system must allow and deny, in the user's
language, using [EARS](https://alistairmavin.com/ears/) templates:

| Pattern | Template | Use for |
| --- | --- | --- |
| Ubiquitous | THE SYSTEM SHALL `<response>` | what gets modeled at all |
| Event-driven | WHEN `<trigger>`, THE SYSTEM SHALL `<response>` | access granted on a request |
| State-driven | WHILE `<state>`, THE SYSTEM SHALL `<response>` | access depending on a standing condition |
| Unwanted behavior | IF `<condition>`, THEN THE SYSTEM SHALL `<response>` | access that must be **denied** |
| Optional feature | WHERE `<feature>`, THE SYSTEM SHALL `<response>` | behavior only when optional data is present |
| Complex | WHILE `<state>`, WHEN `<trigger>`, THE SYSTEM SHALL `<response>` | both a state and a request |

Keep it **implementation-neutral** — no entity types, no `permit`/`forbid`, no
attribute names. That restraint is the value: a requirement that already names
the policy can't tell you the policy is wrong. Use `SHALL` only, one behavior per
requirement, and stable IDs (`FR-n` for structural/feature requirements, `AR-n`
for authorization requirements) that you append to rather than renumber.

Those IDs are the join key that keeps the three documents honest:

```
EARS.md requirement  →  policy @id         →  cedartests.json name   →  STORIES.md heading
    AR-7             →  @id("PhotoJudge")  →  "AR-7: judge views …"  →  "## Story (AR-7): …"
```

Then two gap checks worth running every time: every `AR-` has at least one test
(a requirement nobody checks), and every test traces to a requirement (behavior
nobody asked for, which will later block a legitimate change).

Draft `EARS.md` *with* the user by proposing precise sentences for them to
correct — reading a wrong requirement is far easier than answering an open
question, and it's how you discover the unstated condition ("…but only during an
active judging session") that would otherwise be missed. Each pattern also hints
at its Cedar shape: Ubiquitous → the schema, WHILE → the policy scope, IF/THEN →
a `forbid`, WHERE → an optional attribute plus a `has` guard.

Full guidance, including the traceability checks and what each pattern maps to:
`references/requirements.md`. Worked example:
`assets/example-project/EARS.md`.

## Choosing how membership works

"Admins can delete", "judges can view contest entries" — how you model that
membership is the most consequential decision in the model, because it decides
whether the check sits in the **policy scope** (indexable, templatable,
transitive) or in a `when` clause. Work down this list and take the first branch
that fits:

1. **Fixed, closed set of names, known when you write the schema** (`admin`,
   `editor`, `viewer`) → **enumerated entity type used as a parent**:
   `entity Role enum ["admin","analyst"]; entity User in [Role];` then
   `permit (principal in App::Role::"analyst", …)`. This is the branch most often
   missed and usually the best one: you get a populated scope *and* the only
   typo-catching Cedar offers. Misspell the role and `cedar validate` fails and
   prints the valid values. Cost: adding a role is a schema change, and an enum
   entity can't have parents, attributes, or tags.
2. **Dynamic, IdP-managed, or nested membership** → **plain entity type as a
   parent**: `entity UserGroup in [UserGroup]; entity User in [UserGroup];` then
   `permit (principal in App::UserGroup::"finance", …)`. Grant and revoke become
   data changes with no policy edit. This is the default when groups come from an
   identity provider, because a groups claim already arrives as parent entities.
3. **A constraint *on* a role rather than the role itself** → **an attribute,
   alongside the group**: keep `principal in App::Role::"approver"` in the scope
   and narrow with `when { principal.approverProjects.contains(resource.project) }`.
   This is the documented cure for role explosion — an attribute *with* the
   group, never instead of it.
4. **No system of record for assignment at all, or a grant that exists *only* as
   a permission** (someone clicked "Share") → **a policy template** with
   `?principal`/`?resource` slots, instantiated per grant with `cedar link`. One
   template per kind of relationship, many links. See `references/modeling.md`
   for the slot rules, the lifecycle cost, and — when the target is AWS Verified
   Permissions — what `ListPolicies` can and can't do for share-management
   screens. Be precise there rather than claiming a policy store can't answer
   "who has access"; it can enumerate links, and the real limits are throughput,
   eventual consistency, and per-resource policy size.

One more rule worth stating: create a single `User` entity type plus group/role
entities, not `entity Admin;` and `entity FinanceUser;`.

Three modeling decisions sit alongside this one:

- **Hierarchy or attribute?** Ask "does access to the container imply access to
  its contents?" Yes → a parent in the hierarchy. No ("the owner of this item")
  → an attribute.
- **Discretionary or rule-based?** Use a template when the grant must be
  individually attributable, is a one-off exception, or exists only to confer
  the permission. Give the template a guardrail condition
  (`when { principal in App::UserGroup::"employees" }`), and model "who may
  grant" as its own action with a rule-based policy.
- **Principals and org hierarchies.** Never make principals members of a tree to
  express scope of authority: a user in a lower node inherits every ancestor's
  policies, so lower users end up with more access. Put a set attribute on the
  principal naming the nodes they oversee (`resource in principal.managedRegions`)
  and let the resource hierarchy fan out. Store each relationship on its
  lower-cardinality end.

Cedar and AVP only decide. The application supplies the entity data on every
request and enforces the decision.

What to avoid, and why it's worth avoiding: a bare `role: String` attribute
checked in a `when` clause is named a "common mistake" in Cedar's own best
practices, with no single-role exception. It costs you scope indexing (the policy
must be evaluated for every request), template compatibility (slots are illegal
in `when` clauses), transitivity, and typo-catching. `roles: Set<String>` has all
of those drawbacks and appears nowhere in Cedar's docs.

The same reasoning extends to any fixed set of values — a status, a tier, a
classification. Closed set compared only for equality → enum entity type. Need
`like`, ordering, or open-ended values → `String`. Values that nest or carry
attributes → regular entities. A fixed set of *operations* → actions and action
groups, which live in the schema so nothing has to be passed as entity data.

Decision details, the full trade-off table, and the silent-DENY footguns of
nested groups: `references/modeling.md`.

## When principals come from a JWT

If the principal's identity arrives in a token — an OIDC provider or an Amazon
Cognito user pool, typically behind AWS Verified Permissions — the claim-to-schema
mapping is **not** yours to choose, so settle it before writing entity types.
Ask:

- Where do principals come from: a local entity store, OIDC, or Cognito?
- **ID token or access token?** The highest-leverage question: ID-token claims
  become **principal attributes**, access-token claims land in **context** under
  `context.token.*`. Two different policy shapes, and changing later means
  refactoring both schema and policies.
- Which claim carries group/role membership, and what's it called? (`cognito:groups`
  for Cognito; configurable, conventionally `groups`, for OIDC.) This claim is
  special — its contents become **parent entities**, never an attribute, which is
  why IdP-backed RBAC maps straight onto branch 2 above and `in`.
- Which claim identifies the user (usually `sub`), and what are the exact names
  of the other claims policies need? Ask for a sample decoded token if one
  exists — it answers these at once and prevents invented claim names.

Two consequences that change the schema: entity IDs are prefixed
(`MyCorp::User::"us-east-1_EXAMPLE|<sub>"`), and claim names keep illegal
characters verbatim, so they're quoted in the schema and reached with brackets —
`"custom:department"?: String` and `principal["custom:department"]`. Make
claim-derived attributes optional and guard them with `has`, since a missing
claim shouldn't fail every request.

Full mapping tables, both token shapes, and what the AWS docs leave unsettled:
`references/identity-sources.md`.

## Checking against AVP (AWS Emulator)

When the user deploys to AWS Verified Permissions, or mentions Cognito,
identity sources, or `IsAuthorizedWithToken`, the local gate isn't the whole
story. AVP has to accept the schema and policies, and the claim mapping has to
produce the principals the tests assume. Check both locally with the
[AWS Emulator](https://github.com/aws/aws-emulator), which serves the AVP and
Cognito APIs on 127.0.0.1 with no AWS account:

```
scripts/aws-emulator.sh start                  # finch or docker (CONTAINER_CMD); builds the image once
scripts/avp-check.sh <project-dir>             # replay cedartests.json via IsAuthorized
scripts/avp-check.sh --token <project-dir>     # Cognito users + ID tokens via IsAuthorizedWithToken
```

`avp-check.sh` creates a STRICT policy store, uploads the schema, policies,
templates, and links, and replays every test. It compares the decision and the
determining policies (as `@id`s) and prints one `RESULT: PASS`/`FAIL`, like the
gate. `--token` builds a user pool from the tests' principals: one user per
principal, its parents as Cognito groups, and its attributes as claims. It
attaches the pool as an identity source and authorizes with each user's real
ID token, so the principal comes from the token. That needs Cognito-style IDs
(`"us-east-1_EXAMPLE|alice"`) and one consistent profile per user. When the
user wants both AVP and Cognito, design the sample world that way from the
start.

A **SKIP** means the case couldn't be expressed as a token (an attribute
Cognito can't carry) or the minted token lacked an expected claim. The emulator
currently omits `custom:*` and `email_verified` from ID tokens. Report SKIPs.
Don't present them as verified. The script only talks to a local endpoint
unless the user sets `AVP_ALLOW_NON_LOCAL=1`. Never set that yourself. Mapping
table, constraints, and the emulator's observed gaps:
`references/aws-emulator.md`.

## Validation levels — keep entity fetching to one hop

`cedar validate --level N` rejects any policy that dereferences entities more
than `N` steps from the request. A dereference is `.attr`, `has`, a tag lookup,
or `in` (which needs ancestors); comparing UIDs with `==` is free. The payoff:
a policy set that validates at level *N* decides identically when the entity
store returns only the **level-*N* slice**. At level 1 that slice is the
principal and resource records (with all ancestors) plus any context
entities — one lookup each, no follow-up queries. Every extra level is another
round of fetches on every request.

So design for level 1 from the start, and treat it as a modeling constraint
alongside the membership decision above:

| Level | Passes | Needs more |
| --- | --- | --- |
| 0 | `principal is App::User`, `context.flag` | any `in` — so no groups |
| 1 | `principal in App::Group::"a"`, `resource.owner == principal`, `resource.dept == principal.dept` | `resource.owner.dept`, `resource.owner in App::Group::"a"` |

When a rule lands at level 2, prefer comparing the reference instead of reading
through it, making the related entity a parent of the resource, or
denormalizing the fact onto the resource; accept level 2 only deliberately, with
a comment saying why, and run the gate with `LEVEL=2`. Dereferencing an entity
literal (`App::User::"bob".dept`) fails at every level. Patterns and the
nested-group slice rule: `references/modeling.md`; CLI details: `references/cli.md`.

## Running the CLI

Full flag reference and the exit-code table are in `references/cli.md`. The
essentials:

- **Validate** (type-check policies against schema, capped at level 1):
  ```
  cedar validate --schema <name>.cedarschema --policies policies.cedar \
    -k cedartemplatelinks.json --level 1
  ```
- **Authorize** one request (ad-hoc probe):
  ```
  cedar authorize --schema <name>.cedarschema --policies policies.cedar \
    -k cedartemplatelinks.json --entities cedarentities.json \
    -l 'PhotoApp::User::"JaneDoe"' -a 'PhotoApp::Action::"viewPhoto"' \
    -r 'PhotoApp::Photo::"JaneDoe.jpg"' -v
  ```
  Prints `ALLOW`/`DENY`; `-v` names the determining policies. **Exit code is 0
  for ALLOW and 2 for DENY** — a 2 is a normal decision, not an error. Drop `-k`
  if the project has no `cedartemplatelinks.json`.
- **Run the test suite**:
  ```
  cedar run-tests --schema <name>.cedarschema --policies policies.cedar \
    -k cedartemplatelinks.json --tests cedartests.json
  ```
- **Format** after editing policies: `cedar format --policies policies.cedar --write`

Add `--schema-format json` when a schema is JSON. Add `-f json` for
machine-readable *error* output (it does not change the ALLOW/DENY text).

Pass `-k` to **`validate`** too, not just `authorize` — it type-checks each link
individually, and a template that passes alone can still have a broken link.

## Testing (`cedartests.json`)

The suite is a JSON array; `cedar run-tests` executes it. This is where the
user's intent is pinned down, so grow it as the model grows — one case for each
rule plus its boundary (the allow, and the deny just past the threshold).

```json
[
  {
    "name": "AR-1: owner views own photo -> allow",
    "request": {
      "principal": "PhotoApp::User::\"JaneDoe\"",
      "action": "PhotoApp::Action::\"viewPhoto\"",
      "resource": "PhotoApp::Photo::\"JaneDoe.jpg\"",
      "context": {}
    },
    "entities": [
      { "uid": {"type":"PhotoApp::User","id":"JaneDoe"}, "attrs": {}, "parents": [] },
      { "uid": {"type":"PhotoApp::Photo","id":"JaneDoe.jpg"},
        "attrs": {"labels":[],"owner":{"__entity":{"type":"PhotoApp::User","id":"JaneDoe"}}},
        "parents": [{"type":"PhotoApp::Application","id":"PhotoApp"}] }
    ],
    "decision": "allow",
    "reason": ["Photo-owner"],
    "num_errors": 0
  }
]
```

Two format rules that cause almost all `run-tests` errors:
- **Request `principal`/`action`/`resource` are string EUIDs**
  (`"PhotoApp::User::\"JohnDoe\""`), but entity `uid` and `parents` are
  `{"type":...,"id":...}` maps (with the namespace inside `type`). Don't mix them
  — a map where a string is expected gives `invalid type: map, expected a string`.
- Each test carries its **own** `entities` array — it does not read the
  project's `cedarentities.json`. This lets one suite exercise many arrangements.

Give each test **only its level-1 slice** — the principal and the resource (plus
any context entities), with every ancestor listed directly in `parents` — not a
copy of the whole world. Entities only compared by UID (the `owner` above) can
be left out. A test that passes on its slice proves the application's entity
fetch is enough, and it shows a reviewer exactly which data decided the case.
Flatten nested groups: a slice with `parents: [g1]` silently DENYs
`principal in g2` even when `g1 in g2`.

`reason` and `num_errors` are **required** — a test missing either fails the
whole file with `missing field \`reason\``. `reason` lists the `@id`s of the
policies that determined the decision (use `[]` for a default-deny where nothing
applied; a `forbid`-driven DENY lists that forbid's id; a template-linked grant
lists the **link** id, not the template id). Because it must match exactly, name
every policy with `@id("…")` and, when unsure of the determining set, run
`cedar authorize -v` on the request and copy back the reported policies.
`num_errors` is the count of policies that error at evaluation — normally `0`.

Prefix each test `name` with the requirement it verifies (`"AR-1: …"`).
`run-tests` prints the name on every run, so a failure tells you which
requirement broke rather than just which case did. Boundary cases share their
requirement's prefix.

## Access stories (`STORIES.md`)

Keep a plain-English spec of the model that a non-Cedar reader can review, and
that mirrors `cedartests.json` one row per test. Write each rule as a Given/When/Then
story followed by an Examples table whose **first column is the expected
`result`** (ALLOW/DENY) and whose remaining columns are the principal, resource,
and the attributes that decide the case. This BDD style makes the intent legible
and makes gaps obvious — every row should have a matching test, and vice versa.

```markdown
## Story (AR-2): admins may view any photo, except others' private ones

Given a user in the `admins` group
When they view a photo
Then access is allowed if the photo is public, and denied if it is private and
owned by someone else

| result | User  | in admins | Photo      | private | owner |
| ------ | ----- | --------- | ---------- | ------- | ----- |
| ALLOW  | alice | yes       | public.jpg | no      | bob   |
| DENY   | alice | yes       | beach.jpg  | yes     | bob   |
```

Cite the requirement ID in the story heading so a reviewer can trace a row back
to the sentence that asked for it. `assets/example-project/STORIES.md` is a full
example. Update this file in the same step you add or change tests, so the
readable spec never drifts from what the engine actually enforces.

## Reviewing the model (`cedar-review.sh`)

`STORIES.md` is written by hand, so it can drift from what the engine checks.
Give the user a review artifact *derived from the tests* instead:

```
scripts/cedar-review.sh <project-dir> > <project-dir>/REVIEW.md
```

It prints the lowest validation level the policy set passes; a **decision
matrix** with one row per test (requirement ID, expected result, request,
context, the entity data in that test's slice, and the policies that determined
it); ALLOW/DENY counts per requirement; and traceability checks. ERRORs (exit 1):
an `AR-` with no test, a test whose ID isn't in `EARS.md`, a policy or link that
never determines any test, an `AR-` with no story heading, or a different number
of story rows than tests. WARNs: a requirement tested only one way, which usually
means a missing boundary case.

Suggest the user review it requirement by requirement: read the `EARS.md`
sentence, then its matrix rows, and ask whether each row is what they meant and
whether a row they'd expect is missing. That's a review of what the engine
enforces, not of the agent's summary of it.

Close every hand-off with the commands for *their* project (substitute the
schema name; drop `-k` if there are no template links — omitting it when there
are makes every link-granted test fail):

```
cedar validate  --schema <name>.cedarschema --policies policies.cedar -k cedartemplatelinks.json --level 1
cedar run-tests --schema <name>.cedarschema --policies policies.cedar -k cedartemplatelinks.json --tests cedartests.json
<skill-dir>/scripts/cedar-check.sh <project-dir>    # both, one PASS/FAIL
<skill-dir>/scripts/cedar-review.sh <project-dir>   # review matrix + traceability
```

If the model targets AVP, add the parity check (and `--token` for Cognito):

```
<skill-dir>/scripts/aws-emulator.sh start
<skill-dir>/scripts/avp-check.sh [--token] <project-dir>
```

## When things surprise you

An unexpected DENY with no determining policy usually means the intended
`permit`'s scope/condition didn't match — a wrong action name, a group
membership missing from `cedarentities.json`, or a false attribute. Three
specific culprits worth checking first: an **intermediate** group entity missing
from a nested chain (membership then fails silently), a misspelled group ID
(which `validate` does not catch), or a template link not passed with `-k`. Use
`cedar authorize -v` to see what fired, and
`cedar evaluate '<the when-clause>' -l … -a … -r … --entities cedarentities.json`
to test one condition in isolation. `references/modeling.md` has the full rundown
and the deeper modeling guidance (templates, forbid-wins, schema-first).

## References

- `references/requirements.md` — EARS patterns, traceability, interview moves.
- `references/cli.md` — every subcommand, flags, exit codes, `--level`.
- `references/syntax.md` — schema, policy, entities, context, request syntax.
- `references/modeling.md` — the modeling method, PARC, membership decisions,
  hierarchy vs. attribute, discretionary vs. rule-based, principal hierarchies,
  enums, templates and guardrails, build checklist,
  designing for level 1, debugging.
- `references/identity-sources.md` — OIDC / Cognito JWT claims onto a schema.
- `references/aws-emulator.md` — replaying tests on AVP / Cognito locally;
  what `--token` builds, SKIP rules, observed emulator gaps.
- `assets/example-project/` — a complete runnable project (namespaced, with
  `EARS.md`, `cedarentities.json`, `cedartests.json`, and `STORIES.md`) to copy.
- `scripts/cedar-check.sh` — the validate+test gate (`LEVEL=1` by default); run
  after every change.
- `scripts/cedar-review.sh` — decision matrix and traceability report derived
  from `cedartests.json`; needs `jq`.
- `scripts/aws-emulator.sh` — start/stop the AWS Emulator container (finch or
  docker) on 127.0.0.1; `env` prints the AWS CLI exports.
- `scripts/avp-check.sh` — replay `cedartests.json` on AVP (`IsAuthorized`), or
  via Cognito ID tokens (`--token`, `IsAuthorizedWithToken`); local-only by default.
- `assets/example-cognito-project/` — a Cognito-backed model that passes both.
