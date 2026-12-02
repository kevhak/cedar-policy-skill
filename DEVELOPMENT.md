# Development guide

How to make changes to the `cedar-authorization` skill in this repo. The skill was built and is iterated with Anthropic's **skill-creator** skill (in Claude Code), which runs the skill against real test prompts, benchmarks it against a baseline, and helps you review outputs before shipping.

## Repo layout

```text
cedar-policy-skill/
├── README.md, LICENSE, NOTICE, .gitignore, DEVELOPMENT.md
└── skills/
    └── cedar-authorization/          # the shipped skill (this is what installs)
        ├── SKILL.md                  # frontmatter + the requirements→edit→validate→test loop
        ├── references/{requirements,cli,syntax,modeling,identity-sources}.md
        ├── scripts/cedar-check.sh    # validate (--level 1) + run-tests gate → one PASS/FAIL
        ├── scripts/cedar-review.sh   # decision matrix + traceability report
        ├── scripts/aws-emulator.sh   # AWS Emulator container (finch/docker) on 127.0.0.1
        ├── scripts/avp-check.sh      # replay tests on AVP (IsAuthorized / --token Cognito)
        └── assets/{example-project,example-cognito-project,aws-emulator}/
```

The skill follows the [Agent Skills spec](https://agentskills.io/specification): `name` must equal the directory name (`cedar-authorization`), `description` carries all the "when to use" triggering text, and bundled `scripts/`/`references/`/`assets/` are loaded on demand (progressive disclosure).

## Prerequisites

- The `cedar` CLI 4.x on PATH (`cedar --version`). Install via the release installer script or `cargo install cedar-policy-cli` — see the README.
- Claude Code with the **skill-creator** plugin, for the benchmarked iteration loop:

  ```text
  /plugin marketplace add anthropics/claude-plugins-official
  /plugin install skill-creator@claude-plugins-official
  ```

- Python 3.10+ (skill-creator's eval-viewer and aggregation scripts need it).

## Quick sanity check (no skill-creator needed)

After any edit to `SKILL.md`, `references/`, `scripts/`, or the example, confirm the reference project still passes the gate:

```bash
skills/cedar-authorization/scripts/cedar-check.sh skills/cedar-authorization/assets/example-project
# expect: RESULT: PASS
skills/cedar-authorization/scripts/cedar-review.sh skills/cedar-authorization/assets/example-project \
  > skills/cedar-authorization/assets/example-project/REVIEW.md
# expect: exit 0, "no traceability errors"; commit the regenerated REVIEW.md
```

Do the same for `assets/example-cognito-project`. If you touched `avp-check.sh`, `aws-emulator.sh`, or either example, also replay both examples on the AWS Emulator (needs finch or docker, the AWS CLI v2, and jq):

```bash
S=skills/cedar-authorization
$S/scripts/aws-emulator.sh start
$S/scripts/avp-check.sh $S/assets/example-project                   # expect: 17 passed, RESULT: PASS
$S/scripts/avp-check.sh $S/assets/example-cognito-project           # expect: 15 passed, RESULT: PASS
$S/scripts/avp-check.sh --token $S/assets/example-cognito-project   # expect: 12 passed, 3 skipped (custom:department
                                                                    #   is missing from emulator ID tokens), RESULT: PASS
$S/scripts/aws-emulator.sh stop
```

If the emulator starts emitting `custom:*` claims, the `--token` run will pass all 15. Update the skip notes in `references/aws-emulator.md` and the example's `STORIES.md` when that happens.

Optionally validate the skill's structure/frontmatter against the spec:

```bash
npx skills-ref validate ./skills/cedar-authorization
```

## Iterating with skill-creator (the real loop)

In Claude Code, from anywhere:

```text
/skill-creator:skill-creator update the cedar-authorization skill at <path-to-this-repo>/skills/cedar-authorization — <what you want to change>
```

skill-creator will:

1. **Snapshot** the current skill as the baseline (so you can measure whether your change helped).
2. **Run test prompts** with the new skill *and* the baseline, in parallel subagents, each producing a real Cedar project with the actual `cedar` CLI.
3. **Grade + benchmark** against assertions (files present, `cedar validate`/`run-tests` pass, the specific rules/tests exist) and open an **eval viewer** in your browser so you can read each output and leave feedback.
4. **Apply your feedback** and re-run, iterating until you're happy.

Tips learned building this skill:

- Write assertions that are *objectively checkable* (a file exists; `cedar validate` exits 0; a named test case is present) — they grade reliably.
- The eval viewer lists **flat files** in each run's `outputs/`; if a run writes a project subdirectory, the outputs won't show until flattened. (skill-creator normally handles this.)
- The viewer needs Python 3.10+; on macOS the system `python3` may be older — use Homebrew's (`/opt/homebrew/bin/python3`).
- Keep the change small per iteration so the benchmark delta is attributable.

## Editing conventions for this skill

When you change the skill, keep these invariants (they're what the reviews converged on):

- **Human-readable Cedar** by default; wrap models in a **namespace** (`App::User::"alice"`).
- **Filenames** the Cedar VS Code extension auto-detects: `*.cedarschema`, `cedarentities.json`, `cedartests.json`, `cedartemplatelinks.json`.
- **Policy scopes** use `is`/`in` (e.g. `resource is App::Doc`) rather than bare `principal`/`resource`.
- Run **`cedar format --write`** on policies after editing.
- Every project ships three specs kept in sync and joined by requirement IDs: **`EARS.md`** (implementation-neutral "shall" statements, `FR-n`/`AR-n`), an executable **`cedartests.json`** suite (each test name prefixed with its requirement ID), and a human-readable **`STORIES.md`** (Given/When/Then, `result` as the first table column, requirement ID in the heading).
- `EARS.md` stays free of Cedar: no entity types, no `permit`/`forbid`, no attribute names. A requirement that names the policy can no longer tell you the policy is wrong.
- The **gate** (`cedar-check.sh`) must stay green; never report a change done without it. It validates at `--level 1`; the example must stay at level 1 and its tests must carry only level-1 slices.
- **Verify behavioral claims against the CLI before writing them down.** Several of this skill's most useful statements (enum typo-catching, `validate -k` catching link-level errors, intermediate group entities being required, slots illegal in `when`) were confirmed by running them, and one earlier claim — that `cedartemplatelinks.json` must be seeded with `[]` — turned out to be wrong. Snippets in `references/` should be pasteable and should validate.

## Releasing

1. Bump `metadata.version` in `skills/cedar-authorization/SKILL.md`.
2. Run the gate + `skills-ref validate`.
3. Commit, tag (`git tag vX.Y.Z`), and push. Users can then `npx skills add kevhak/cedar-policy-skill@vX.Y.Z`.

Current version: **0.10.0** (pre-1.0 — API/layout may still change based on feedback).
