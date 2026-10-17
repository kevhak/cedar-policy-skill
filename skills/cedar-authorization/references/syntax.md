# Cedar syntax reference (human-readable format)

The skill authors in the human-readable format (`.cedarschema` for schemas, `.cedar` for policies). Convert to JSON only when a downstream tool needs it: `cedar translate-schema --direction cedar-to-json` / `cedar translate-policy --direction cedar-to-json`. Comments are dropped in translation.

All examples below use the bundled PhotoApp model (`assets/example-project/`).

## Schema (`*.cedarschema`)

Declares the entity types, their attributes and hierarchy, and which actions apply to which principal/resource types. This is what `validate` checks policies against.

**Wrap the model in a namespace by default.** Production Cedar models qualify their types under a namespace, so entities read as `PhotoApp::User::"JaneDoe"` and actions as `PhotoApp::Action::"viewPhoto"`. Reference types with the `PhotoApp::` prefix in policies, entities, and requests.

```cedarschema
namespace PhotoApp {
  entity Album;
  entity Role;
  entity UserGroup;
  entity User in [UserGroup, Role];        // a User may sit under a group AND a role
  entity Photo in [Application, Album] = {
    "labels": Set<String>,                 // a set of tags, e.g. "private", "contest"
    "owner": User,                         // an attribute whose value is an entity
    "subjects"?: Set<User>                 // trailing ? = optional attribute
  };
  entity Application;

  // Actions: which principal/resource types they apply to, and the context shape.
  action "editPhoto" appliesTo {
    principal: [User],                     // required
    resource: [Photo],                     // required
    context: {}                            // optional; {} = no context
  };
  action "viewPhoto" appliesTo {
    principal: [User],
    resource: [Photo],
    context: { "judgingSession"?: Bool }   // optional context attribute
  };
  action "deletePhoto" appliesTo {
    principal: [User],
    resource: [Photo],
    context: {}
  };
}
```

Notes:

- Primitives: `String`, `Long`, `Bool`. Also `Set<T>`, nested `Record` `{ k: T }`, entity refs by name, extension types (`ipaddr`, `decimal`, `datetime`, `duration`).
- `namespace PhotoApp { … }` groups declarations; references become `PhotoApp::User`, `PhotoApp::Action::"viewPhoto"`.
- Attribute names may be quoted (`"labels"`) or bare (`labels`); a trailing `?` on the name (`"subjects"?`) marks it optional. Quote any name that isn't a bare identifier — a claim like `"cognito:username"` must be quoted in the schema and reached with `principal["cognito:username"]` in policies (see `identity-sources.md`).
- `type TokenContext = { "token": { "scope": Set<String> } };` — a named common type, referenced wherever a type is expected (e.g. `context: TokenContext`). Declare a shape once instead of repeating it in every action.
- `entity Photo { ... } tags String;` — entity tags.
- Every declaration ends with `;`. `//` comments allowed (human format only).

### Enumerated entity types

A fixed, closed set of values gets its own form — `enum` with the complete list
of allowed entity IDs. Requires `cedar` ≥ 4.4 (Cedar language 4.3).

```cedarschema
entity Role enum ["PhotoJudge"];              // a closed set of role names
entity Status enum ["active", "suspended"];
entity User in [UserGroup, Role];             // enum types work as parents
entity Account = { "status": Status };        // and as attribute types
```

The payoff is that the validator knows the legal values, so a typo is a build
error rather than a permanent silent DENY:

```
$ cedar validate --schema s.cedarschema --policies p.cedar
× policy set validation failed
╰─▶ for policy `role-typo`: entity `App::Role::"PhotoJudg"` is of an
    enumerated entity type, but `"PhotoJudg"` is not declared as a valid eid
 help: valid entity eids: "PhotoJudge"
```

The equivalent `principal.role == "PhotoJudg"` on a `String` attribute, and the
equivalent `principal in App::UserGroup::"PhotoJudg"` on a plain entity type,
both pass validation with no warning and then deny forever. That contrast is the
main reason to reach for an enum — see `modeling.md` for when it's the right
choice.

The `enum` form replaces the rest of the declaration: an enum entity may not
have `in`, attributes, or `tags` (each is a parse error), and the list may not be
empty. Enum entities need **no** record in `cedarentities.json`, and a bad ID in
the entity data is rejected when the file is parsed.

## Policies (`*.cedar`)

```cedar
permit | forbid ( <scope> )
when { <bool expr> }
unless { <bool expr> } ;
```

The **scope** constrains the three request variables with `==`, `in`, or `is` (prefer these over a bare variable — see `modeling.md`):

```cedar
// ABAC: owner gets full access. `is` states the principal/resource types.
@id("Photo-owner")
permit (
  principal is PhotoApp::User,
  action in [PhotoApp::Action::"viewPhoto",
             PhotoApp::Action::"editPhoto",
             PhotoApp::Action::"deletePhoto"],
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.owner == principal };

// RBAC: a role, plus context and a Set membership test.
@id("PhotoJudge")
permit (
  principal in PhotoApp::Role::"PhotoJudge",   // membership via the hierarchy
  action == PhotoApp::Action::"viewPhoto",     // exact action
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.labels.contains("contest") }
when { context has judgingSession && context.judgingSession == true };  // ANDed whens

// forbid-wins: a matching forbid overrides every permit.
@id("Photo-labels-private")
forbid (
  principal is PhotoApp::User,
  action,                                       // bare = any action
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.labels.contains("private") }
unless { resource.owner == principal };         // owner exception

// Template: slots ?principal / ?resource, instantiated with `cedar link`.
@id("viewPhoto-template")
permit (
  principal in ?principal,
  action == PhotoApp::Action::"viewPhoto",
  resource in ?resource
);
```

`@id("...")` gives a policy a stable name that appears in `authorize --verbose` and in the **required** `reason` array of `run-tests`. **Always name your policies** — otherwise the auto IDs (`policy0`…) shift when you reorder and silently break test `reason` fields.

Expressions support: `&&` `||` `!`, comparisons, `.attr`, `has` (attribute/context presence: `resource has subjects`, `context has judgingSession`), `in`, `like` (glob on strings), `if…then…else`, set ops (`.contains`, `.containsAll`, `.containsAny`), and the `principal`/`action`/`resource`/`context` variables. Multiple `when`/`unless` clauses on one policy are ANDed.

## Entities (`cedarentities.json`)

The data the request runs against — the "world". Array of `{uid, attrs, parents}`, with the namespace inside the `type` field:

```json
[
  { "uid": {"type":"PhotoApp::User","id":"JaneDoe"},
    "attrs": {},
    "parents": [{"type":"PhotoApp::UserGroup","id":"DoeFamily"}] },
  { "uid": {"type":"PhotoApp::UserGroup","id":"DoeFamily"}, "attrs": {}, "parents": [] },
  { "uid": {"type":"PhotoApp::Photo","id":"nightclub.jpg"},
    "attrs": {
      "labels": ["private"],
      "owner": {"__entity": {"type":"PhotoApp::User","id":"JaneDoe"}}
    },
    "parents": [
      {"type":"PhotoApp::Application","id":"PhotoApp"},
      {"type":"PhotoApp::Album","id":"JaneVacation"}
    ] }
]
```

- `parents` builds the hierarchy that `in` traverses (group/role membership, album/application containment). List **every** entity that appears — groups, roles, albums, the application — or `in` checks silently miss.
- Entity-reference attribute values use `{"__entity":{"type":...,"id":...}}` (see `owner`); a bare `{"type":...,"id":...}` also parses. `Set` attributes are JSON arrays (`"labels": ["private"]`).
- Extension values use `{"__extn":{"fn":"ip","arg":"10.0.0.1"}}` — same shape for
  `decimal`, `datetime`, and `duration` (see below).

## Time-bounded access (`datetime` / `duration`)

Cedar has **no clock**: there is no `now()`. The current time must arrive in the
request context, stamped by your backend — never by the client, or a time
restriction is worthless. Don't reach for a `String` date out of habit; the
`datetime` extension type gives ordered comparison and arithmetic, so "on this
date", "during this window", and "not expired" are all expressible:

```cedarschema
namespace School {
  entity Subject;
  entity Teacher;
  // The coverage assignment carries the window, so the window is data, not policy.
  entity Assignment = {
    "holder": Teacher,
    "subject": Subject,
    "validFrom": datetime,
    "window": duration
  };
  entity Grade = { "subject": Subject };
  action "updateGrade" appliesTo {
    principal: [Teacher],
    resource: [Grade],
    context: { "now": datetime, "assignment": Assignment }
  };
}
```

```cedar
@id("substitute-updates-covered-subject")
permit (
  principal is School::Teacher,
  action == School::Action::"updateGrade",
  resource is School::Grade
)
when { context.assignment.holder == principal }                     // not someone else's
when { context.assignment.subject == resource.subject }
when { context.now >= context.assignment.validFrom }
when { context.now < context.assignment.validFrom.offset(context.assignment.window) };
```

Other useful forms: `context.now.toDate() == datetime("2026-10-17")` for a single
calendar day, and `context.now.durationSince(x) < duration("24h")` for a
freshness check.

Constructors take ISO-8601 strings: `datetime("2026-10-17")`,
`datetime("2026-10-17T08:00:00Z")`, `duration("8h")` (also `d`, `m`, `s`, `ms`).
In entity and context JSON they're extension values:
`{"__extn":{"fn":"datetime","arg":"2026-10-17T08:00:00Z"}}`.

A `String` date compared with `==` is only adequate when the rule really is
exact-equality on one calendar day in one timezone. The moment someone asks for
a period, an expiry, or "the school day", a string forces lexicographic
comparisons that silently misbehave across formats — use `datetime`.

## Context (`context.json`) and requests

Context is a plain JSON object matching the action's `context` shape; may be `{}`:

```json
{ "judgingSession": true }
```

A full request (for `authorize --request-json` and every `run-tests` `request`) uses **string EUIDs** (namespace included):

```json
{ "principal": "PhotoApp::User::\"JorgeSouza\"",
  "action": "PhotoApp::Action::\"viewPhoto\"",
  "resource": "PhotoApp::Photo::\"sunset.jpg\"",
  "context": { "judgingSession": true } }
```
