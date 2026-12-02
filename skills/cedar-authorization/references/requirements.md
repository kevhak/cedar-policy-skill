# Writing authorization requirements in EARS (`EARS.md`)

Read this when starting a model, or when a user's access rules arrive as prose,
a ticket, or a conversation. The job is to pin the requirements down *before*
choosing entity types, so the Cedar model is a translation of something agreed
rather than a guess you then rationalize.

EARS is the [Easy Approach to Requirements Syntax](https://alistairmavin.com/ears/):
a small set of sentence templates that constrain how a requirement is phrased
without forcing a formal notation. It fits authorization unusually well, because
an authorization rule *is* a conditional obligation — "while X, when Y, allow Z"
— and that is exactly what the EARS patterns spell out.

`assets/example-project/EARS.md` is a complete worked example for the PhotoApp
model. Read it alongside this file.

## Why bother, when you already write STORIES.md and tests

The three documents answer different questions, and each catches mistakes the
others can't:

| File | Question it answers | Audience |
| --- | --- | --- |
| `EARS.md` | What must the system allow and deny? | the person who owns the requirement |
| `cedartests.json` | Does the engine actually do that? | the `cedar` CLI |
| `STORIES.md` | Can a reviewer see that it does, at a glance? | a non-Cedar stakeholder |

`EARS.md` is deliberately **implementation-neutral**: no entity types, no
attribute names, no `permit`/`forbid`, no Cedar at all. That constraint is the
whole value. Once you write "the system shall allow a user to view a photo they
own", you have committed to a *behavior*, and you are then free to discover that
ownership is best modeled as a `Photo.owner` attribute rather than an
`OwnerOf` relationship — without the requirement changing. If the requirement
document already says "`permit` when `resource.owner == principal`", it has
stopped being a requirement and become a restatement of the policy, and it can
no longer tell you the policy is wrong.

It also surfaces the requirements nobody stated. Writing out the Ubiquitous
feature requirements forces the question "how many roles can a user hold?" and
"is this label a fixed set or free text?" — the two questions that most often
determine whether the model should use a group hierarchy, an enumerated entity
type, or a plain attribute (see `modeling.md`).

## The six patterns

EARS has five patterns plus a Complex combination. For authorization, map them
like this:

| Pattern | Template | Use for |
| --- | --- | --- |
| Ubiquitous | THE SYSTEM SHALL `<response>` | feature / structural requirements — what gets modeled at all |
| Event-driven | WHEN `<trigger>`, THE SYSTEM SHALL `<response>` | access granted on a request |
| State-driven | WHILE `<state>`, THE SYSTEM SHALL `<response>` | access that depends on a standing condition |
| Unwanted behavior | IF `<condition>`, THEN THE SYSTEM SHALL `<response>` | access that must be **denied** |
| Optional feature | WHERE `<feature>`, THE SYSTEM SHALL `<response>` | behavior that applies only when optional data is present |
| Complex | WHILE `<state>`, WHEN `<trigger>`, THE SYSTEM SHALL `<response>` | access conditioned on both a state and a request |

The pattern you pick is itself information, because each one points at a
different part of a Cedar policy:

- **Ubiquitous** → the schema. "A user may belong to one or more user groups"
  is `entity User in [UserGroup]`. "Every photo has exactly one owning user" is
  a required `owner: User` attribute — and the word *exactly one* is what tells
  you it's a scalar and not a `Set<User>`.
- **Event-driven** (WHEN) → the action, and usually the policy scope. The
  trigger is the request.
- **State-driven** (WHILE) → a condition that is true of the world before the
  request arrives: group membership, a role, a label. Often the policy scope
  (`principal in …`) or a `when` clause over an attribute.
- **Unwanted behavior** (IF/THEN) → a `forbid`. This mapping is near-exact and
  very useful: Cedar is deny-by-default, so a requirement only *needs* the
  IF/THEN form when the denial must beat a grant that would otherwise apply.
  If you write an IF/THEN requirement and the resulting model has no `forbid`,
  re-read it — either the requirement is just restating the default deny (drop
  it), or you've missed a `forbid`.
- **Optional feature** (WHERE) → an optional schema attribute (`subjects?:`)
  and therefore a `has` guard in the policy. The WHERE keyword is your reminder
  that strict validation will reject a bare access to that attribute.
- **Complex** → a policy with both a populated scope and a `when` clause.

## Conventions that make requirements traceable

Follow these in the documents you write; the example EARS.md uses all of them.

- **SHALL only.** No should/can/will/may. A requirement either binds or isn't a
  requirement. "Should" is how an optional behavior sneaks in and then gets
  implemented as mandatory (or vice versa) without anyone deciding.
- **One behavior per requirement.** If a sentence needs an "and" between two
  decisions, it's two requirements. The reason is mechanical: each requirement
  should map to a verifiable decision, so a test can pass or fail it alone.
  Two operations on the same resource (view and update) are two requirements,
  even when the same persona does both.
- **Group authorization requirements by resource, not by persona.** A heading
  per resource type puts every rule that touches one kind of thing in one
  place, which is where conflicts and gaps show up. Keep `AR-` numbering
  stable across the groups.
- **Start with the rules you know.** A Cedar model is easy to extend with new
  types, personas, actions, and policies, so the document doesn't have to be
  complete before modeling starts.
- **Stable IDs.** `FR-n` for the feature/structural requirements, `AR-n` for the
  authorization requirements. Never renumber — append. The IDs are the join key
  between the three documents, so a renumber silently rewires every reference.
- **State the default deny once** as a Ubiquitous requirement (the example's
  `FR-10`) rather than writing a denial requirement for every rule you didn't
  grant. Cedar already denies by default; enumerating the non-grants makes the
  document longer and less honest about where the real prohibitions are.
- **Say "exactly one" / "one or more" explicitly.** Cardinality in a Ubiquitous
  requirement is what decides scalar-vs-`Set` and attribute-vs-hierarchy later.
  Vague cardinality is the single most expensive ambiguity to leave in.
- **Note precedence** where a denial must override a grant. The example's "Notes
  on precedence" section is what justifies `forbid … unless` instead of
  narrowing every `permit`.

## Traceability: the chain that keeps the model honest

The point of the IDs is that every link is checkable:

```
EARS.md requirement  →  policy @id           →  cedartests.json test name  →  STORIES.md row
    AR-7             →  @id("PhotoJudge")    →  "AR-7: judge views …"      →  "## Story (AR-7): …"
```

Carry the requirement ID in the **test name** (`"AR-7: judge views contest
photo in session -> allow"`). `cedar run-tests` prints the name on every run, so
a failure tells you which requirement broke, not just which line of JSON did.
(`run-tests` tolerates extra keys in a test object, so a `"requirement": "AR-7"`
field also works — but it never appears in output, which defeats the purpose.)

Then two gap checks, both cheap and both worth doing every time you touch the
model:

1. **Every AR has at least one test.** A requirement with no test is a claim
   nobody is checking. An `AR-` with no matching test name is the fastest signal
   that a rule was discussed and then dropped.
2. **Every test traces to an AR or FR.** A test with no requirement means either
   the requirement is undocumented (write it) or the test is pinning down
   behavior nobody asked for (which will eventually block a legitimate change,
   because now it looks like intent).

Boundary tests are the exception worth naming: the deny-just-past-the-threshold
case belongs to the same requirement as its allow, so `AR-7` reasonably has
three tests (in session → allow, out of session → deny, no context → deny). Give
them all the `AR-7:` prefix.

## Writing EARS.md during the interview

Draft it *with* the user, not after. The useful move is to come back with the
requirements already written in EARS form and ask them to correct it — reading a
precise wrong sentence is much easier than answering an open question. A user who
says "judges can see contest entries" will not volunteer "only during judging",
but they will immediately object to:

> **AR-7:** WHILE a user holds the photo-judge role, WHEN that user requests to
> view a photo labeled as a contest entry, THE SYSTEM SHALL allow the request.

…with "no, only during an active judging session" — which is the Complex pattern
and a `context` attribute you would otherwise have missed.

Read the finished statements back for what they reveal, because each item
becomes part of the model:

- **Personas**: the distinct kinds of actors, which become groups.
- **Resource types**: the kinds of things being protected.
- **Actions**: the operations on each resource type.
- **Containers**: what resources sit in, and how many levels deep.
  Permissions are often granted at a container level.
- **Relationships**: "owns this item", "is responsible for this container",
  "acts on behalf of". Each one is data the application must supply at
  authorization time, so ask where it lives.
- **Discretionary grants**: any rule that reads like "a user may grant…" or
  "…when shared with them". Mark it, because it becomes a template rather than
  a rule-based policy (see "Discretionary or rule-based?" in `modeling.md`).

Two questions to always resolve before leaving the document:

- For each "group" or "role" word the user used: **how many can one user hold,
  is the set of names fixed, and who maintains the list?** This decides group
  hierarchy vs. enumerated entity type vs. attribute. See the membership
  decision table in `modeling.md`.
- For each principal attribute: **where does the value come from at request
  time?** If the answer is a JWT, the claim names and token type constrain the
  schema — see `identity-sources.md`.

## Keeping it current

Update `EARS.md` in the same change as the policy, for the same reason you
update `STORIES.md`: a requirements document that drifts is worse than none,
because it still reads as authoritative. When the user asks for a behavior
change, change the requirement first — it's the cheapest place to discover that
what they asked for contradicts `AR-3`.
