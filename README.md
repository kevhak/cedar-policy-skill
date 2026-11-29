# cedar-policy-skill

An [Agent Skill](https://agentskills.io) that helps AI coding agents design, validate, and test authorization models written in the [Cedar policy language](https://www.cedarpolicy.com/) using the local `cedar` CLI.

The skill turns plain-English access rules ("owners can edit their own docs", "only admins can delete", "managers approve expenses under $5000") into a Cedar schema + policies, and runs the real `cedar` CLI to validate and test after **every** change — so the model never drifts from stated intent.

## What it does

- **Requirements first**: captures the access rules as [EARS](https://alistairmavin.com/ears/) "shall" statements in an `EARS.md`, implementation-neutral and traceable by ID.
- **Schema-first modeling** in human-readable Cedar syntax, wrapped in a namespace (`App::User::"alice"`).
- **Membership decision logic**: whether a role belongs in the entity hierarchy as a group, as an enumerated entity type (which makes a misspelled role a `validate` error instead of a silent DENY), or as an attribute that constrains a group.
- **JWT claim mapping**: asks about the identity source and claim names, and maps OIDC / Amazon Cognito ID- and access-token claims onto the schema.
- **Validate + test on every edit** via a bundled gate script (`cedar validate --level 1` + `cedar run-tests` → one PASS/FAIL).
- **Level-aware design**: keeps policies at [validation level 1](https://docs.cedarpolicy.com/policies/level-validation.html), so each request needs only the principal and resource from the entity store, and writes tests that carry just that slice.
- **Systematic review**: `cedar-review.sh` renders the test suite as a decision matrix with traceability checks against `EARS.md`, `STORIES.md`, and the policies.
- **Executable + readable specs**: a `cedartests.json` suite plus a `STORIES.md` (Given/When/Then tables mirroring the tests), traced back to the requirements.
- **AVP + Cognito parity on the [AWS Emulator](https://github.com/aws/aws-emulator)**: `avp-check.sh` replays the test suite through Amazon Verified Permissions `IsAuthorized` on a local emulator (STRICT schema validation, same decision and determining policies). `--token` goes further: it creates Cognito users and groups from the tests, mints real ID tokens, and authorizes them with `IsAuthorizedWithToken`. No AWS account is used.
- **Debugging guidance** for the classic "unexpected DENY" (reads determining policies with `cedar authorize -v`, isolates conditions with `cedar evaluate`).

The three specs are joined by requirement IDs, so a failing test names the requirement it broke:

```text
EARS.md requirement  →  policy @id         →  cedartests.json name   →  STORIES.md heading
    AR-7             →  @id("PhotoJudge")  →  "AR-7: judge views …"  →  "## Story (AR-7): …"
```

## Prerequisites

The `cedar` CLI (v4.x):

```bash
# Prebuilt binary via the release installer script (no Rust toolchain needed):
curl --proto '=https' --tlsv1.2 -LsSf \
  https://github.com/cedar-policy/cedar/releases/latest/download/cedar-policy-cli-installer.sh | sh
#   Windows PowerShell:
#   irm https://github.com/cedar-policy/cedar/releases/latest/download/cedar-policy-cli-installer.ps1 | iex
#   Or download a platform archive from https://github.com/cedar-policy/cedar/releases

# Or from source (needs a Rust toolchain):
cargo install cedar-policy-cli

cedar --version                  # expect 4.x
```

No official Homebrew formula exists yet.

Optional, for the AVP / Cognito parity check: [`finch`](https://runfinch.com/) or `docker`, the AWS CLI v2, and `jq`. `scripts/aws-emulator.sh start` builds the AWS Emulator image from the bundled Dockerfile and runs it on `127.0.0.1:9297`. Set `CONTAINER_CMD=docker` to prefer Docker when both are installed.

## Install

Works with 18+ agents (Claude Code, Cursor, Copilot, Cline, …) via the [skills CLI](https://skills.sh):

```bash
npx skills add kevhak/cedar-policy-skill
```

This repo contains a single skill, so the command above installs it. To be explicit (or when browsing a multi-skill repo):

```bash
npx skills add kevhak/cedar-policy-skill --skill cedar-authorization
npx skills add kevhak/cedar-policy-skill --list      # list skills without installing
```

### Manual install (Claude Code)

Copy the skill folder into your skills directory:

```bash
# personal (all projects)
cp -r skills/cedar-authorization ~/.claude/skills/
# or project-scoped
cp -r skills/cedar-authorization .claude/skills/
```

Reload the agent and it will pick up the skill.

## What's inside

```text
skills/cedar-authorization/
├── SKILL.md              # the skill: requirements → edit → validate → test loop
├── references/
│   ├── requirements.md   # EARS patterns, traceability, interview moves
│   ├── cli.md            # every cedar subcommand, flags, exit codes
│   ├── syntax.md         # schema / policy / entities / request syntax
│   ├── modeling.md       # PARC, membership decisions, enums, templates, debugging
│   ├── identity-sources.md  # OIDC / Cognito JWT claims onto a schema
│   └── aws-emulator.md   # replay tests on AVP / Cognito locally; emulator gaps
├── scripts/
│   ├── cedar-check.sh    # validate (--level 1) + run-tests gate → single PASS/FAIL
│   ├── cedar-review.sh   # decision matrix + traceability report (needs jq)
│   ├── aws-emulator.sh   # start/stop the AWS Emulator (finch or docker), print AWS CLI env
│   └── avp-check.sh      # replay cedartests.json on AVP; --token via Cognito + IsAuthorizedWithToken
└── assets/
    ├── example-project/          # a complete, runnable PhotoApp model to copy:
    │   # EARS.md, photoapp.cedarschema, policies.cedar, cedarentities.json,
    │   # cedartemplatelinks.json, cedartests.json (17 cases), STORIES.md, REVIEW.md
    ├── example-cognito-project/  # DocShare: Cognito-prefixed IDs, groups claim, custom: claim
    └── aws-emulator/Dockerfile   # AWS Emulator image (Amazon Linux 2023 + emulator RPM)
```

The bundled example is a PhotoApp Cedar model (requirements, schema, policies, entities)
adapted from [`kevhak/sec402-code-talk`](https://github.com/kevhak/sec402-code-talk)
covering group RBAC, a role as an enumerated entity type, owner/subject/label ABAC,
a `forbid` that overrides a grant, context-conditional access, and a template with
links — validated and tested end to end (`cedar run-tests` → 17/17), with every test
named after the EARS requirement it verifies.

## Validate the skill

Using the reference tooling from the [Agent Skills spec](https://agentskills.io/specification):

```bash
skills-ref validate ./skills/cedar-authorization
```

## Contributing / development

See [DEVELOPMENT.md](DEVELOPMENT.md) for how to iterate on this skill with Anthropic's
skill-creator (benchmarked eval loop) and the editing conventions to preserve.

## License

[Apache-2.0](LICENSE) — matching the [cedar-policy](https://github.com/cedar-policy) projects.
