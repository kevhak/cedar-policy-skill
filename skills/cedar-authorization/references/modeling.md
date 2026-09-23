# Authorization modeling with Cedar

Read this when translating a user's plain-English access rules into a Cedar model. The goal is a schema + policies that say exactly what the user means and nothing more.

## The mental model: PARC

Every authorization decision answers one question: *may this **principal** perform this **action** on this **resource**, given this **context**?* Cedar evaluates the policy set against `(principal, action, resource, context)` plus the entity store and returns ALLOW/DENY and which policies were determining.

- **Principal** — who is acting (`PhotoApp::User::"JaneDoe"` — an entity).
- **Action** — what they're trying to do (`PhotoApp::Action::"viewPhoto"` — an entity).
- **Resource** — what they're acting on (`PhotoApp::Photo::"sunset.jpg"` — an entity).
- **Context** — request-time facts not owned by any entity: an active judging session, MFA used, source IP, time of day.

When interviewing the user, drive toward naming these four. "A photo judge may view a contest photo, but only during an active judging session" decomposes to: principal `User` in role `PhotoJudge`, action `viewPhoto`, resource `Photo` (with a `labels` set that includes `"contest"`), context `{ judgingSession: Bool }`.

## Two decision rules that shape everything

1. **Default deny.** With no matching `permit`, the answer is DENY. You grant access by writing `permit`s.
2. **Forbid wins.** Any matching `forbid` overrides every `permit`. Model hard prohibitions and carve-outs as `forbid … unless { … }`, not by trying to avoid writing a `permit`.

So the shape of most models is: broad `permit`s for the normal grants, plus targeted `forbid`s for the "…but never when X" rules.

## RBAC vs ABAC — and mixing them

- **RBAC** (role/group based) → the entity hierarchy + `in`. Put users in groups/roles (`parents` in cedarentities.json), test with `principal in PhotoApp::UserGroup::"DoeFamily"` or `principal in PhotoApp::Role::"PhotoJudge"`. Resources nest too (`resource in PhotoApp::Album::"JaneVacation"`).
- **ABAC** (attribute based) → schema attributes + `when`/`unless`. `when { resource.owner == principal }`, `when { resource.labels.contains("contest") }`, `when { context has judgingSession && context.judgingSession }` (guard optional attributes with `has`).

They compose in a single policy — RBAC in the scope, ABAC in the condition:

```cedar
permit (
  principal in PhotoApp::Role::"PhotoJudge",
  action == PhotoApp::Action::"viewPhoto",
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.labels.contains("contest")
       && context has judgingSession && context.judgingSession };
```

(Access an *optional* context/attribute only after a `has` guard, or strict validation rejects it.)

Prefer expressing a rule the way the user thinks about it. If they say "the Doe family" or "judges", that's a group/role (RBAC). If they say "the owner", "the people pictured", or "contest photos", that's an attribute (ABAC).

## Templates — RBAC grants at scale

When the same rule is granted to many principal/resource pairs (e.g. "share this album with that user/group"), don't write one policy per grant. Write a **template** with slots and instantiate it once per grant with `cedar link`:

```cedar
@id("viewPhoto-template")
permit (
  principal in ?principal,
  action == PhotoApp::Action::"viewPhoto",
  resource in ?resource
);
```

```bash
cedar link --policies policies.cedar --template-id viewPhoto-template \
  --new-id JohnDoe-JaneVacation \
  --arguments '{"?principal":"PhotoApp::User::\"JohnDoe\"","?resource":"PhotoApp::Album::\"JaneVacation\""}' \
  --template-linked cedartemplatelinks.json
```

Slots are only `?principal` and `?resource`. The links file (`cedartemplatelinks.json`) must exist first — seed it with `[]`. Pass it to `authorize`/`validate`/`run-tests` with `-k/--template-linked` (the gate script does this automatically when the file is present). The bundled example uses this template to grant the DoeFamily→DoePhotos and JohnDoe→JaneVacation views.

## Schema-first workflow

Author the schema **before or alongside** the policies, because `validate` uses it to catch the errors that otherwise show up as baffling silent DENYs:

- attribute typos (`resource.ownr`) → "attribute not found, did you mean owner?"
- type mismatches (`resource.labels == "private"` — a `Set` compared to a `String`) → "types ... are not compatible"; use `resource.labels.contains("private")`
- an action applied to a principal/resource type its `appliesTo` doesn't list
- undeclared entity types

The loop: **edit → `validate` → `run-tests`**. A policy that references an attribute not in the schema is a validation error, not a runtime surprise. Keep the schema tight (mark only genuinely-optional attributes with `?`) so validation catches more.

## Reading a DENY

A DENY with no determining policy means *nothing permitted it* — usually the intended `permit`'s scope or condition didn't match (wrong action name, missing group/role membership in cedarentities.json, an attribute that was false, or a template link that wasn't passed with `-k`). Use `cedar authorize -v` to see which policies fired, and `cedar evaluate '<the when clause>' -l … -a … -r … --entities cedarentities.json` to check a condition in isolation. A DENY *with* a determining `forbid` (e.g. `Photo-labels-private`) means a prohibition matched — check its `when`/`unless`.

## Good habits for the model

- Name every policy with `@id("descriptive-name")` — stable IDs make `authorize -v` and test `reason` fields readable and reorder-proof.
- Constrain the scope with `is` (and `in`) instead of leaving `principal`/`resource` bare: `permit (principal is PhotoApp::User, action, resource in PhotoApp::Application::"PhotoApp")`. Stating the types the policy targets makes intent explicit and lets the validator flag a policy that can never apply. Reach for a bare variable only when the rule genuinely spans all types.
- Run `cedar format --policies <file> --write` after editing so policies stay canonically formatted (consistent indentation/wrapping); `--check` is the CI-friendly read-only variant.
- Keep one policy per rule the user stated; don't fuse unrelated rules into one big `when`.
- Add a `run-tests` case for each rule **and its boundary** (the allow case and the deny case just past the threshold). Tests are the executable record of intent.
- Mirror those cases in `STORIES.md` as Given/When/Then scenarios with an Examples table (first column = `result`). It's the version a non-Cedar stakeholder can read and sign off on, and keeping the two in lockstep surfaces missing cases in either direction.
- Represent every group/role/album/parent as an actual entity in `cedarentities.json`, or `in` checks silently fail.
- Wrap the model in a namespace (`namespace PhotoApp { … }`) so types are qualified (`PhotoApp::User`); it matches production usage and avoids type-name collisions.
- Populate `cedarentities.json` with a small but realistic sample world (named users, groups, resources with real attributes), not throwaway placeholders — it makes probes and stories concrete.

## A worked real-world model

The bundled `assets/example-project/` **is** a worked PhotoApp model — users,
groups, albums, photos with `labels`/`subjects`, a judging role, a private-photo
`forbid`, context-conditional judging, and a shared-album template. Study it and
its `STORIES.md` when modeling richer hierarchies, `Set` attributes, and
context-based rules.

It is adapted from [`kevhak/sec402-code-talk`](https://github.com/kevhak/sec402-code-talk),
which additionally shows the same model driven through the **Cedar TypeScript SDK**
(`@cedar-policy/cedar-wasm`) with a `.test.ts` harness — useful when you need to
enforce the same policies from application code rather than the CLI. Its README
**Stories** section is the BDD source this skill's `STORIES.md` style follows.
