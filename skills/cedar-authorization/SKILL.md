---
name: cedar-authorization
description: >-
  Design, edit, validate, and test authorization models written in the Cedar
  policy language using the local `cedar` CLI. Use this whenever the user wants
  to build or change access-control / permissions rules with Cedar — writing or
  editing a Cedar schema (.cedarschema), policies (.cedar), entities, or
  templates; translating plain-English access rules ("owners can edit their own
  docs", "only admins can delete", "managers approve expenses under $5000") into
  a Cedar model; running `cedar validate`, `cedar authorize`, or
  `cedar run-tests`; or debugging why a Cedar request is unexpectedly ALLOWed or
  DENIED. Also trigger on mentions of Cedar policies, RBAC/ABAC modeling with
  Cedar, AWS Verified Permissions policy authoring, `.cedar`/`.cedarschema`
  files, or the `cedar` CLI — even if the user doesn't name the tool explicitly.
  Prefer this skill over hand-writing Cedar from memory, because it validates and
  tests every change against the real CLI instead of guessing.
license: Apache-2.0
compatibility: Requires the `cedar` CLI 4.x (cargo install cedar-policy-cli)
metadata:
  author: kevhak
  version: "0.5.0"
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

1. **Understand the rule** in PARC terms — principal, action, resource, context.
   See `references/modeling.md` for turning English into a model. Ask the user
   only what you genuinely can't infer; come with a proposed model, not a blank
   questionnaire.
2. **Edit** the schema and/or policies in human-readable syntax
   (`*.cedarschema`, `*.cedar`). Constrain each policy's scope with `is` (and
   `in`) rather than leaving `principal`/`resource` bare — e.g.
   `permit (principal is App::User, action, resource is App::Doc)` — so the
   policy states the types it targets and the validator can catch misuse. Then
   normalize formatting: `cedar format --policies policies.cedar --write`.
   Syntax details: `references/syntax.md`.
3. **Check** — run the gate and read the result:
   ```
   scripts/cedar-check.sh <project-dir>
   ```
   It runs `cedar validate` then `cedar run-tests` and prints one `RESULT: PASS`
   or `RESULT: FAIL`. Fix any failure before moving on — a validation error means
   the policy is malformed or references something not in the schema; a test
   failure means the model no longer matches intent.
4. **Add/adjust tests** for the rule you just changed (see Testing below), then
   re-run the gate.
5. **Update `STORIES.md`** so the human-readable spec matches the tests (see
   Access stories below), then show the user the passing result and what changed.

Never report a change as done without a green gate. If the user asks for a
one-off "what would happen if…", use `cedar authorize` directly (step below) and
then offer to capture it as a permanent test.

## Project layout

Author projects in this layout so the gate script and commands find everything:

```
<project>/
├── <name>.cedarschema        # entity types, attributes, hierarchy, actions
├── policies.cedar             # the permit/forbid policies (name each with @id)
├── cedarentities.json         # the "world": users, groups, resources + parents
├── cedartests.json            # cedar run-tests cases — the executable spec
├── cedartemplatelinks.json    # OPTIONAL: template-linked policies (cedar link)
└── STORIES.md                 # human-readable access spec, mirrors cedartests.json
```

The bundled `assets/example-project/` is a complete, working PhotoApp model in
exactly this shape — copy it to start. It exercises the full range: group + role
RBAC, owner/subject/label ABAC, a `forbid` that wins over a grant, context
(`judgingSession`), and a **template** with links. `cedartemplatelinks.json` only
appears when the model uses templates (see `references/modeling.md`); the gate
script passes it automatically when present. Don't use `cedar new`: it emits a
*JSON* schema and placeholder names, which fights the human-readable workflow.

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

## Running the CLI

Full flag reference and the exit-code table are in `references/cli.md`. The
essentials:

- **Validate** (type-check policies against schema):
  ```
  cedar validate --schema <name>.cedarschema --policies policies.cedar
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

## Testing (`cedartests.json`)

The suite is a JSON array; `cedar run-tests` executes it. This is where the
user's intent is pinned down, so grow it as the model grows — one case for each
rule plus its boundary (the allow, and the deny just past the threshold).

```json
[
  {
    "name": "owner views own photo -> allow",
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

`reason` and `num_errors` are **required** — a test missing either fails the
whole file with `missing field \`reason\``. `reason` lists the `@id`s of the
policies that determined the decision (use `[]` for a default-deny where nothing
applied; a `forbid`-driven DENY lists that forbid's id). Because it must match
exactly, name every policy with `@id("…")` and, when unsure of the determining
set, run `cedar authorize -v` on the request and copy back the reported policies.
`num_errors` is the count of policies that error at evaluation — normally `0`.

## Access stories (`STORIES.md`)

Keep a plain-English spec of the model that a non-Cedar reader can review, and
that mirrors `cedartests.json` one row per test. Write each rule as a Given/When/Then
story followed by an Examples table whose **first column is the expected
`result`** (ALLOW/DENY) and whose remaining columns are the principal, resource,
and the attributes that decide the case. This BDD style makes the intent legible
and makes gaps obvious — every row should have a matching test, and vice versa.

```markdown
## Story: admins may view any photo, except others' private ones

Given a user in the `admins` group
When they view a photo
Then access is allowed if the photo is public, and denied if it is private and
owned by someone else

| result | User  | in admins | Photo      | private | owner |
| ------ | ----- | --------- | ---------- | ------- | ----- |
| ALLOW  | alice | yes       | public.jpg | no      | bob   |
| DENY   | alice | yes       | beach.jpg  | yes     | bob   |
```

`assets/example-project/STORIES.md` is a full example. Update this file in the
same step you add or change tests, so the readable spec never drifts from what
the engine actually enforces.

## When things surprise you

An unexpected DENY with no determining policy usually means the intended
`permit`'s scope/condition didn't match — a wrong action name, a group
membership missing from `cedarentities.json`, or a false attribute. Use
`cedar authorize -v` to see what fired, and
`cedar evaluate '<the when-clause>' -l … -a … -r … --entities cedarentities.json`
to test one condition in isolation. `references/modeling.md` has the full rundown
and the deeper modeling guidance (templates, forbid-wins, schema-first).

## References

- `references/cli.md` — every subcommand, flags, exit codes, output format.
- `references/syntax.md` — schema, policy, entities, context, request syntax.
- `references/modeling.md` — PARC, RBAC/ABAC, templates, schema-first, debugging.
- `assets/example-project/` — a complete runnable project (namespaced, with
  `cedarentities.json`, `cedartests.json`, and `STORIES.md`) to copy from.
- `scripts/cedar-check.sh` — the validate+test gate; run after every change.
