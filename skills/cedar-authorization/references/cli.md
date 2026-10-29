# Cedar CLI reference (`cedar` 4.x)

The one behavior that trips people up: **`cedar authorize` exits `0` for ALLOW and `2` for DENY.** A `2` is a normal DENY, not a crash. Exit codes overall:

| Command | Outcome | Exit |
|---|---|---|
| authorize | ALLOW | 0 |
| authorize | DENY | 2 |
| authorize | hard error (bad input, parse failure) | 1 |
| validate | passed | 0 |
| validate | validation failed (semantic type errors) | 3 |
| validate | IO/parse error (e.g. missing schema file) | 1 |
| run-tests | all passed | 0 |
| run-tests | any test failed / bad test file | 1 |
| format --check | already formatted / would reformat | 0 / 1 |

Because DENY=2 and validate-fail=3 are both "nonzero but not a crash", raw exit codes are easy to misread. `scripts/cedar-check.sh` wraps validate+run-tests into a single PASS/FAIL so you never have to during the edit loop. Also note: **`-f json` formats only *error* diagnostics — it does NOT turn an authorize decision into JSON.** A DENY still prints the plain text `DENY`; parse `--verbose` output for the determining policies.

All commands take `-f/--error-format human|plain|json`. Use `--error-format json` when you need to parse errors programmatically; default `human` is best for reading.

Schema format is inferred by *you*, not the file name: pass `--schema-format json` when the schema is JSON. Human-syntax schemas (`.cedarschema`) are the default (`--schema-format cedar`).

## validate — type-check policies against the schema

```bash
cedar validate --schema photoapp.cedarschema --policies policies.cedar -k cedartemplatelinks.json
```

- `-s/--schema <FILE>` (required), `-p/--policies <FILE>` (stdin if omitted)
- `--schema-format cedar|json` (default cedar), `--policy-format cedar|json`
- `-k/--template-linked <FILE>` — the `cedar link` output (`cedartemplatelinks.json`); include it whenever the policy set has a template. `validate` type-checks **each link individually**, so a template that passes on its own can still have an invalid link (e.g. `?principal` bound to the wrong type → `for policy 'bad-link', unable to find an applicable action given the policy scope constraints`, keyed by the link ID). Omitting `-k` validates the template body only and reports nothing about the actual grants.
- `--deny-warnings` — treat warnings as failure (good for CI)
- `--validation-mode strict|permissive|partial` (default strict; keep strict)
- `--level <N>` — also reject any policy that dereferences entities more than `N` steps from the request (see Level validation below). The gate script passes `--level 1` by default.
- Exit `0` = passed, `3` = validation failed (semantic type errors), `1` = IO/parse error. Errors point at the exact line and explain the type mismatch, e.g. "the types Bool and String are not compatible".

Validation catches: attributes that don't exist, wrong types, actions applied to principal/resource types the schema doesn't allow, unknown entity types, and bad IDs of **enumerated** entity types.

It does **not** check entity IDs of ordinary types: `principal in App::UserGroup::"tpyo"` and `principal.role == "admni"` both pass validation and then deny silently forever. That asymmetry is the practical argument for modeling a fixed set of role names as an enum — see `references/modeling.md`.

**Always validate before authorize/run-tests** — most "why is my policy ignored" bugs are validation errors.

### Level validation (`--level`)

A **dereference** is any operation that needs data about an entity rather than just its UID: attribute access (`.attr`, `["attr"]`), `has`, `getTag`/`hasTag` (on the first operand), and `in` (on the left operand, because it needs that entity's ancestors). Comparing UIDs with `==` is not a dereference. The *level* of a policy is its longest chain of dereferences starting from the request's root entities — `principal`, `action`, `resource`, and entities inside `context`.

```bash
cedar validate --schema photoapp.cedarschema --policies policies.cedar -k cedartemplatelinks.json --level 1
```

| Level | Example that passes | Example that needs a higher level |
|---|---|---|
| 0 | `principal is App::User`, `action == …`, `context.flag` | `principal in App::Group::"a"` (needs ancestors) |
| 1 | `principal in App::Group::"a"`, `resource.owner == principal`, `resource.dept == principal.dept`, `principal in resource.owner`, `context.requester.dept` | `resource.owner.dept == …`, `resource.owner in App::Group::"a"` |
| 2 | `resource.owner.dept == principal.dept`, `principal.manager.dept == "x"` | `resource.owner.manager.dept` |

(Each row verified with `cedar validate --level` on 4.13.) Template slots count like any other `in`: `principal in ?principal` is level 1. **Dereferencing an entity literal fails at every level** — `App::User::"bob".dept` is rejected even with `--level 5`, because a literal isn't part of the request and nothing would fetch it. A failure names the policy and the offending expression: `for policy 'Photo-owner', this policy requires level 1, which exceeds the maximum allowed level (0)`.

Why it matters: a policy set validated at level *n* gives the **same decision** when the entity store returns only the *level-n slice* — the root entities, plus whatever their attributes reference, repeated *n* times. At level 1 that slice is just the principal and the resource (with their ancestors), which is one lookup each. The Cedar library doesn't build slices for you; the application (or entity store) does. See `references/modeling.md` for designing toward level 1.

`--level` exists only on `validate`; `run-tests` and `authorize` evaluate with whatever entities you hand them. To prove the slice is enough, give each test only the slice (see `run-tests` below).

## authorize — evaluate one request

```bash
cedar authorize \
  --schema photoapp.cedarschema --policies policies.cedar -k cedartemplatelinks.json \
  --entities cedarentities.json \
  -l 'PhotoApp::User::"JaneDoe"' -a 'PhotoApp::Action::"viewPhoto"' \
  -r 'PhotoApp::Photo::"JaneDoe.jpg"' -v
```

- `-l/--principal`, `-a/--action`, `-r/--resource` — EUIDs as strings (namespace included)
- `--entities <FILE>` (required) — the entity store (JSON)
- `-c/--context <FILE>` — JSON object of context attributes (e.g. `{"judgingSession":true}`)
- `-k/--template-linked <FILE>` — template links; needed when a grant comes from a `cedar link`
- `--request-json <FILE>` — supply the whole request as JSON instead of `-l/-a/-r/-c`
- `-s/--schema` — optional but recommended; enables request validation (`--request-validation true` by default rejects requests that don't fit the schema)
- `-v/--verbose` — prints which policies determined the decision (their `@id`s)
- `-t/--timing`
- Prints `ALLOW` or `DENY`. Exit `0`=ALLOW, `2`=DENY, `1`=error (e.g. malformed input).

Use `authorize` for ad-hoc "what happens if…" probes. Promote anything worth keeping into `cedartests.json` so it's checked on every change.

## run-tests — the regression suite

```bash
cedar run-tests --schema photoapp.cedarschema --policies policies.cedar \
  -k cedartemplatelinks.json --tests cedartests.json
```

- `--tests <FILE>` (required), plus the same schema/policies/format flags; add `-k` when the model uses templates
- Exit `0` = all passed, `1` = one or more failed (or a test file format error).

Test file = JSON array. **Request EUIDs are strings; entity `uid`/`parents` are `{type,id}` maps** (namespace inside `type`). Mixing these up gives `invalid type: map, expected a string`.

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

Fields: `name` (optional), `request` (same shape as `--request-json`), `entities` (same shape as `--entities`), `decision` `"allow"|"deny"`, `reason` (**required** — array of the determining policy `@id`s; use `[]` for a default-deny where no policy applied), `num_errors` (**required** — expected count of erroring policies, usually `0`). Omitting `reason` or `num_errors` fails the whole test file with `missing field \`reason\``. Because `reason` must match exactly, name policies with `@id` and, when unsure, run `cedar authorize -v` on the request to read back the determining policies (a DENY driven by a `forbid` lists that forbid's id; a default-deny lists none → `[]`).

For a template-linked grant, `reason` holds the **link id** (`"JohnDoe-JaneVacation"`), not the template id — expecting the template id fails with `missing reason(s)`.

`name` is printed on every run, so prefix it with the `EARS.md` requirement ID (`"AR-7: judge views contest photo in session -> allow"`) and a failure tells you which requirement broke. Extra keys in a test object are tolerated but never shown, so the name is the place to put it.

Each test carries its **own** entities, so a test is self-contained — you don't reuse the project's `cedarentities.json`. This lets one suite cover many entity arrangements.

Make each test's `entities` the **level slice** the application will actually fetch, not a copy of the whole world. At level 1 that is the principal and the resource, with every ancestor listed directly in `parents` (transitive ancestors flattened in — a slice that lists only `G1` makes `principal in G2` DENY even when `G1 in G2`). A test that passes on its slice proves the PEP's entity fetch is sufficient, and it shows a reviewer exactly which data decided the case. Entities that are only compared by UID (`resource.owner == principal`) don't need to be present. To trim a suite that copies the world into every test:

```bash
jq '[.[] | . as $t | .entities |= map(select(.uid as $u | "\($u.type)::\"\($u.id)\"" | . == $t.request.principal or . == $t.request.resource))]' cedartests.json
```

(Add entities from `context`, if any, and flatten nested-group ancestors yourself — the filter does neither.)

## Other commands

- `cedar format --policies policies.cedar --write` — canonical formatting; `-w` writes in place, `-c` checks without changing (CI). Run after editing policies.
- `cedar check-parse --policies f.cedar [--schema s --entities e]` — parse-only, no type-checking. Rarely needed; `validate` is stricter.
- `cedar new --name DIR` — scaffolds a project, **but uses JSON schema (`schema.cedarschema.json`) and placeholder entity names**. For human-syntax projects, prefer the layout in `SKILL.md` over `cedar new`.
- `cedar link --policies policies.cedar --template-id viewPhoto-template --new-id JohnDoe-JaneVacation --arguments '{"?principal":"PhotoApp::User::\"JohnDoe\"","?resource":"PhotoApp::Album::\"JaneVacation\""}' --template-linked cedartemplatelinks.json` — instantiate a template. Creates `cedartemplatelinks.json` if absent and appends on each call, so there's no need to seed it. `--template-id` matches the template's `@id`; `--new-id` becomes the link id that shows up in `authorize -v` and test `reason`s. See `references/modeling.md` for templates.
- `cedar translate-schema --direction cedar-to-json --schema photoapp.cedarschema` — human ⇄ JSON schema. Use `--direction json-to-cedar` to convert a JSON schema to readable syntax. (Comments are dropped.)
- `cedar translate-policy` — human ⇄ JSON policy syntax.
- `cedar evaluate '<expr>' -l ... -a ... -r ... [--entities ...]` — evaluate a single Cedar expression against a request; handy for debugging a `when` clause in isolation.
- `cedar partially-authorize` / `tpe` — partial evaluation with unknowns (advanced).
- `cedar symcc` — symbolic analysis (advanced; proves properties across all inputs).
