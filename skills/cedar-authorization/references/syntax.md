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

- Primitives: `String`, `Long`, `Bool`. Also `Set<T>`, nested `Record` `{ k: T }`, entity refs by name, extension types (`ipaddr`, `decimal`).
- `namespace PhotoApp { … }` groups declarations; references become `PhotoApp::User`, `PhotoApp::Action::"viewPhoto"`.
- Attribute names may be quoted (`"labels"`) or bare (`labels`); a trailing `?` on the name (`"subjects"?`) marks it optional.
- `entity Role enum ["PhotoJudge"];` — enumerated entities. `entity Photo { ... } tags String;` — entity tags.
- Every declaration ends with `;`. `//` comments allowed (human format only).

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
- Extension values use `{"__extn":{"fn":"ip","arg":"10.0.0.1"}}`.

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
