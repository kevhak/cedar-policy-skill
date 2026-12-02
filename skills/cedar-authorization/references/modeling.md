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

## The method: requirements to model, in order

Define the model before writing any policy. Work through these steps in order. Each one feeds the next, and the sections below cover each step in depth.

1. **Write requirement statements** (`EARS.md`), one rule each, grouped by resource and numbered. See `requirements.md`.
2. **Map personas to principals**: one `User` type, personas as groups. See "Deciding how membership is modeled".
3. **Define resource types, containers, and actions.** See "Resource types and actions".
4. **Model resource hierarchies**, using the container test. See "Hierarchy or attribute?".
5. **Classify each statement as discretionary or rule-based.** See "Discretionary or rule-based?".
6. **Map each statement to policies**: a template for discretionary grants, a group-scoped policy for a plain role, and a group-scoped policy with a relationship condition for everything else.
7. **Connect principals to hierarchies by attribute, not membership.** See "Principal hierarchies are inverted".

Then check the result against the "Checklist before you build" at the end of this file.

## Resource types and actions

Read the nouns and verbs in the requirement statements.

- **Each kind of protected object is an entity type**, and so is each container it sits in (collection, folder, project, account). Permissions are usually granted at a container level, so the containers have to exist as types.
- **Name actions after business operations** (`approveTimesheet`, `submitExpense`), not generic verbs. If one action applies to many unrelated resource types, it is too coarse. Split it, and use an action group for the coarse view (see "Action groups" below).
- **An action that creates a resource applies to the container, not the new resource.** The resource doesn't exist at decision time, so there's nothing to pass as `resource`. Declare `action createDoc appliesTo { principal: [User], resource: [Folder] }` and authorize against the target folder.
- Two closely related actions that share principal and resource types can share one policy (`action in [App::Action::"view", App::Action::"comment"]`). Different conditions mean different policies.

## Hierarchy or attribute?

Entities can be members of other entities, transitively, and a policy scoped to a container covers everything beneath it. Decide each containment-like relationship with one question:

> **Does granting access to the container imply access to its contents?**

- **Yes** → a hierarchy. Declare the parent with `in [...]` in the schema (`memberOfTypes` in JSON) and test with `resource in App::Folder::"x"`.
- **No: it's a fact to test, not a permission to propagate** ("the owner of this item", "the approver of this request") → an attribute, compared in a `when` clause.

A hierarchy can be as deep as the business needs, and permission can be granted at any level. There are two ways to type the levels:

| | One entity type per level (`Region`, `Site`, `Floor`) | One self-referential type (`entity Node in [Node]`) |
| --- | --- | --- |
| Validation | type-checked per level; `resource is App::Site` is meaningful | can't tell levels apart |
| Policies and attributes | one per level | fewer |
| Changing depth | schema change | data change |

Prefer one type per level unless the depth is genuinely open-ended. Principal hierarchies are a different matter: see "Principal hierarchies are inverted" below.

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

## Deciding how membership is modeled

"Admins can delete", "judges can view contest entries", "the finance team sees finance reports" — every model has rules like these, and they can be expressed three ways. The choice is the most consequential one in the model, because it determines whether the membership check lives in the **policy scope** or in a `when` clause, and that in turn decides whether the policy can be indexed, templated, or validated.

Cedar's own guidance is unusually direct here. [Best practice: When possible, populate the policy scope](https://docs.cedarpolicy.com/bestpractices/bp-populate-policy-scope.html) names "Modeling roles and groups as attributes" as **Mistake 1**:

> A common mistake is to model roles or groups as string attributes on the principal entity and then use `when` clauses to check them. Instead, model roles and groups as parent entities in the Cedar entity hierarchy.

There is no "unless the user only has one role" exception anywhere in the docs, and [Best practice: Use role-based access control](https://docs.cedarpolicy.com/bestpractices/bp-implementing-roles.html) treats multi-role as the normal case ("A principal can be assigned to many roles, or none at all") while still recommending groups. So **cardinality is not the deciding axis** — the questions below are.

### The decision

Work down this list and take the first branch that fits.

**1. Is the set of names fixed, closed, and known when you author the schema?** (`admin`/`editor`/`viewer`; a handful of roles that change when the code changes.) → **Enumerated entity type, used as a parent.**

```cedarschema
entity Role enum ["admin", "analyst", "viewer"];
entity User in [Role];
```
```cedar
permit (principal in App::Role::"analyst", action == App::Action::"view", resource is App::Doc);
```

This is the best of both worlds and the branch most often missed. You get the hierarchy's populated scope *and* typo-catching that no other option offers — misspell the role and `cedar validate` fails with the list of valid values:

```
for policy `role-typo`: entity `App::Role::"analyts"` is of an enumerated
entity type, but `"analyts"` is not declared as a valid eid
help: valid entity eids: "admin", "analyst", "viewer"
```

Compare the alternatives on exactly that input: `principal.role == "analyts"` validates clean, and so does `principal in App::UserGroup::"analyts"`. Both then deny silently forever. Requires `cedar` ≥ 4.4 (Cedar language 4.3).

Costs: adding a role is a **schema change**, and an enum entity can have no attributes, no tags, and no parents of its own — so the role itself can't sit in a hierarchy. If roles need to nest (`seniorAnalyst` implies `analyst`), take branch 2 instead.

**2. Is membership dynamic, maintained outside the policy store, or nested?** (groups from an IdP; teams users join and leave; group-of-groups.) → **Plain entity type as a parent.**

```cedarschema
entity UserGroup in [UserGroup];   // the `in [UserGroup]` is what permits nesting
entity User in [UserGroup];
```
```cedar
permit (principal in App::UserGroup::"finance", action == App::Action::"view", resource is App::Report);
```

This is the default for anything an identity provider owns — and if principals come from a JWT, the groups claim *already* arrives as parent entities, so this branch is free (see `identity-sources.md`). Grant and revoke become data changes with no policy edit.

Cost: no typo-checking on the group ID at all, and nested membership has a sharp edge covered under "Group hierarchy footguns" below.

**3. Does one principal type need a different *entity type* per kind of user?** → No. Create one `User` type plus group/role entities. [Best practice: Take advantage of user groups](https://docs.cedarpolicy.com/bestpractices/bp-user-groups.html) is explicit: "we recommend only creating one user type, such as `User`, and creating Groups that map to the different kinds of users you have". Don't write `entity Admin;` and `entity FinanceUser;`. The deciding test: **can one identity hold more than one persona, or move from one persona to another?** If either answer is yes (and it almost always is), personas are groups. With this pattern the schema doesn't tell personas apart. Group membership does.

**4. Is the thing you're modeling a *constraint on* a role rather than the role itself?** → **Scalar or Set attribute, alongside the group.**

This is where attributes are the documented right answer. The role stays in the scope; the attribute narrows which resources it reaches. Cedar calls this a *role-associated attribute*, named after the role:

```cedar
permit (
  principal in App::Role::"approver",
  action == App::Action::"approve",
  resource is App::Timesheet
)
when { principal.approverProjects.contains(resource.project) };
```

The motivating case from the docs: a company starting hundreds of projects a year would otherwise need `Approver-project03344`, `Approver-project03345`, … thousands of IdP groups. The documented cure for group explosion is a role-associated attribute **alongside** the group — never collapsing the role into a string.

Also legitimately attributes: relationships your application already stores for non-authorization reasons. Prefer a `Set` of entity references over strings, so you can use `in`:

```cedarschema
entity User = { "primaryOnAccounts": Set<Account> };
```
```cedar
when { resource in principal.primaryOnAccounts }
```

Because `in` is transitive, a set that names a *container* also matches every resource nested beneath it, even one of a different type. The policy can target `resource is App::Doc` while the principal's set names `Site` or `Region` entities above the doc.

**Which end holds the relationship.** The same relationship can be stored on either end: an attribute on the resource that points at a principal (`resource.owner == principal`), or a set on the principal that points at resources or containers (`resource in principal.managedSites`). Both are level 1. By default, **store it on the end with lower cardinality**:

- A large set travels with every request and costs more to evaluate. A document has one owner, but a user may own thousands of documents, so `owner` belongs on the document.
- Cleanup is easier. Deleting the entity that holds the attribute removes the relationship with it. Storing it on the other end means finding and editing every entity that points at it.

Each relationship a statement mentions becomes data the application must supply on every request. Write down which entity holds it and who keeps it current.

**5. Is there no system of record for assignment at all?** → **Policy templates.** See below; this is the documented fallback, not a first choice.

### What a bare scalar role attribute actually costs

If you're still tempted by `entity User = { "role": String }` with `when { principal.role == "admin" }`, these are the four things you give up. They're worth knowing so the trade-off is deliberate:

- **Scope indexing.** The policy is unconstrained in `principal`, so it must be fetched and evaluated for *every* request for that action. With the role in the scope, the engine can skip the policy entirely for principals who aren't members.
- **Template compatibility.** Slots are legal only in the scope, never in a `when` clause (verified: `found template slot ?principal in a 'when' clause`). A role check in a `when` clause is structurally un-templatable.
- **Transitivity.** `in` is transitive and reflexive, so a hierarchy gives you "manager implies employee" for free. An attribute comparison gives you nothing.
- **Typo-catching.** Branch 1 catches a bad role at validation time. A string value is never checked — not as a scalar, not inside `Set<String>.contains()`.

`roles: Set<String>` is the weakest option: it has every drawback above and appears nowhere in Cedar's documentation as a membership mechanism.

### Group hierarchy footguns

Two behaviors verified against `cedar` 4.12.0 that cause silent, confusing DENYs:

- **Every intermediate group entity must be present in the entity data.** With `alice → g1 → g2`, a policy testing `principal in App::UserGroup::"g2"` returns ALLOW when `g1`'s record is in the file and **DENY, with no error**, when it's missing. The engine computes the closure from the records it has; an absent link just isn't there. A leaf group with no parents of its own doesn't need its own record (reflexivity and direct parentage work without it), which is exactly why this is easy to get wrong.
- **Nesting must be declared.** `entity UserGroup;` with a `UserGroup` parent in the data fails entity parsing — you need `entity UserGroup in [UserGroup];`. The hierarchy must also be acyclic.

Also note `in` takes a **single** entity on the right in the policy *scope* — `principal in [A, B]` is a parse error there, though it's fine in a `when` clause (and `action in [...]` is allowed in the scope).

### Roles that are limited in scope or time

A common requirement shape: "a substitute teacher has teacher permissions, but only for one subject on one date", "a contractor has reviewer access until their end date", "a break-glass operator has admin rights for the next hour". There's an inviting way to model this that is **wrong**, and it's worth knowing why.

The tempting shape is to nest the restricted role under the full one so it inherits every grant, then clamp it with one broad `forbid`:

```cedar
// DON'T: inherit everything, then claw it back
entity Role in [Role];   // SubstituteTeacher in [Teacher]
@id("substitute-clamp")
forbid (principal in App::Role::"SubstituteTeacher", action, resource)
unless { /* assigned subject and today's date match */ };
```

It looks elegant — forbid-wins, one place to maintain, automatically covers future teacher grants. But a `forbid` scoped to the principal applies to **that principal in all their capacities**, not just the capacity you were restricting. Give a regular teacher a substitute assignment — exactly what happens when someone covers a colleague's class — and the clamp revokes their *ordinary* teacher access on every other day. Verified:

```
$ cedar authorize ... -l 'User::"MayaOkafor"' -a 'Action::"updateGrades"' -r 'GradeRecord::"SamLee-Math-Q1"'
DENY
note: this decision was due to the following policies:
  Substitute-limited-to-assigned-subject-and-date
```

Maya teaches Math; the request is her own subject on a day she isn't substituting. Removing the substitute role from her makes the identical request ALLOW. The design can only be kept safe by a rule that no person ever holds both roles — an unenforceable constraint on data, and false in the common case.

Two shapes that work instead:

1. **Don't nest; restate.** Keep the restricted role out of the hierarchy under the full one and write its grants separately, with the restriction in the `when`. More policies, but a person's capabilities are the *union* of their roles, which is what principals of least surprise and least privilege both want. Adding a grant for the full role then deliberately does not leak to the restricted one.
2. **Put the restriction on an assignment entity** and name it on the request: `entity Assignment = { "holder": User, "subject": Subject, "validFrom": datetime, "window": duration }`, with the policy checking `context.assignment.holder == principal` and the subject/time fields. This is safe because the request supplies only an *identifier* — every fact is read from the entity store, so pointing at someone else's assignment grants nothing. Test that case explicitly.

Shape 2 also works around a real Cedar limitation worth knowing: **there is no existential quantifier over a set.** The set operations are `contains`, `containsAll`, and `containsAny` — nothing that says "∃ an element of this set matching both of these conditions". So a user holding several assignments cannot be expressed as `principal.assignments` plus a condition; two separate sets (`coveredSubjects` and `coveredDates`) is a tempting substitute and is **wrong**, because it cross-products — a substitute covering math on Monday and biology on Tuesday would reach math on Tuesday. Keep the paired facts on one record and have the application name the candidate on the request.

For the time dimension itself, use the `datetime`/`duration` extension types rather than string dates — see "Time-bounded access" in `references/syntax.md`. Cedar has no clock, so the current time must come in via context, stamped by your backend.

### Principal hierarchies are inverted

Resource hierarchies are intuitive: permission on a parent extends to its children. Principal hierarchies work the other way. If principals are members of nodes in a tree (`entity User in [Site]; entity Site in [Region];`), a user placed in a **lower** node is also `in` every ancestor, so they pick up the policies attached to every level above. A user placed in a **higher** node gets none of the policies attached below. Lower principals accumulate more permission, which is the opposite of what an org chart or a regional structure means.

So **don't make principals members of nodes in a resource-style hierarchy.** Instead:

- **Associate the principal with the node by an attribute**, usually a set so one person can oversee several nodes: `entity User in [UserGroup] = { "managedRegions"?: Set<Region> };`.
- **Let the resource hierarchy do the fan-out.** The policy grants access to everything under the named node:

  ```cedar
  @id("regional-manager-view")
  permit (
    principal in App::UserGroup::"regionalManagers",
    action == App::Action::"view",
    resource is App::Doc
  )
  when { principal has managedRegions && resource in principal.managedRegions };
  ```

  Verified at level 1: a doc whose ancestors include `Region::"west"` is ALLOW for a regional manager with `managedRegions: [west]`.
- **Keep the role group in the scope** even though the attribute alone would decide the case. It keeps the scope tight, so the policy is skipped for everyone else.
- **Use one attribute and one policy per level** when each level is its own entity type (`managedRegions`, `managedSites`).
- **Extend someone's authority by adding a node to their set.** The policy stays the same. One person can hold roles at more than one level.

The rule: use the hierarchy to group resources for top-down fan-out, and connect principals to it with an attribute naming the node they have authority over. (Groups of *principals*, like `UserGroup in [UserGroup]`, are fine. The inversion only bites when principals are placed inside the resource tree to express scope of authority.)

### Action groups — the same idea for actions

Actions nest too, and the mechanics are better: action groups are declared in the **schema**, so nothing has to be passed as entity data at request time.

```cedarschema
action "readOnly";
action "viewPhoto" in [readOnly] appliesTo { principal: [User], resource: [Photo], context: {} };
```
```cedar
permit (principal in App::Role::"analyst", action in App::Action::"readOnly", resource is App::Doc);
```

The payoff: adding a new action to the role means adding it to the action group in the schema — **no policy changes**. Keep the individual actions fine-grained per resource type and use groups for the coarse view, rather than inventing one generic `View` action that spans unrelated resource types.

## Fixed sets of values: enum entity vs. String

The branch-1 reasoning generalizes past roles to any fixed set of values — a status, a tier, a classification, a region.

| | Enum entity type | `String` attribute |
| --- | --- | --- |
| Typo caught by `validate` | **yes**, and it lists the valid values | no — never, at any granularity |
| Bad value in entity data | rejected when parsing entities | accepted |
| `==` comparison, `Set<T>.contains` | yes | yes |
| `like`, ordering, substring | **no** | yes |
| Hierarchy (`in` with real nesting) | no — enums can have no parents | n/a |
| Attributes on the value | no | n/a |
| Adding a value | schema change | data only |
| Must appear in `cedarentities.json` | **no** | n/a |

```cedarschema
entity Status enum ["active", "suspended", "closed"];
entity Account = { "status": Status };
```
```cedar
when { resource.status == App::Status::"active" }
```

The rule from [RFC 53](https://github.com/cedar-policy/rfcs/blob/main/text/0053-enum-entities.md), which introduced the feature: enums are for when "you have a fixed set of possible values, and the only thing you want to do with the values is compare them for equality."

So: **closed set + equality only + changes at the pace of code → enum entity.** Need `like`, ordering, or open-ended values → `String`. Need the values to nest or carry attributes → regular entities with a declared hierarchy. And if the fixed set describes *operations*, those are actions and action groups, not an enum.

A Cedar "enum that is also a string" does not exist — RFC 53 explicitly rejected enumerated primitive values because that would require subtyping. Picking the enum means giving up string operations, by design, not by oversight.

Two practical notes: `Set<Status>` works and is validated; and a singleton enum (`entity Application enum ["PhotoApp"]`) is the idiomatic way to type the one-and-only root container.

## Templates — grants that exist only as permissions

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

`cedar link` creates `cedartemplatelinks.json` if it doesn't exist and appends on each call. Pass it to `authorize`/`validate`/`run-tests` with `-k/--template-linked` (the gate script does this automatically when the file is present). The bundled example uses this template to grant the DoeFamily→DoePhotos and JohnDoe→JaneVacation views.

### When a template is the right tool

The decision rule from [Best practice: Use attributes or templates to represent relationships](https://docs.cedarpolicy.com/bestpractices/bp-relationship-representation.html) is about *where the relationship already lives*:

> When to use one or the other depends on whether or not the relation is already stored in your application database and used for other reasons such as compliance. If it is, take the attribute-based approach. If not, then take the template-based approach.

> If the relationship between resources exists solely for the purpose of permissions management then it's appropriate to store this relationship as a template-linked policy.

So the test is: **is this grant derivable from data the app already owns?** If yes, it's an attribute or a group. If the only record of it is that someone clicked "Share" — the grant *is* the data — that's a template. Templates are also the documented fallback for roles when there's no IdP to track assignment; with an IdP, groups win.

### Discretionary or rule-based?

Make this call for each requirement statement early, because it decides the schema, where the data lives, and how access is granted and revoked.

- **Discretionary**: an application user grants access by creating a policy for a specific, named principal. Each grant is its own policy: create it to grant, delete it to revoke. In Cedar this is a template link.
- **Rule-based**: written once and applied to a whole class of principals. Each grant is derived from entity data such as group memberships, attributes, and relationships.

Choose **discretionary** when the statement has any of these traits:

- The grant must be audited or individually attributable, so you need to know who granted a specific permission.
- The grant is ad hoc, or a one-off exception to the general rules.
- The relationship exists solely to confer this permission, and the application doesn't otherwise track it.

Otherwise choose **rule-based**: a general rule driven by data the application already manages. Record the choice and the reason next to the requirement.

**Who may create a discretionary grant is itself a rule-based statement.** Model it as a separate action (`shareAlbum`, applying to the album) with its own rule-based policy, for example "the album's owner may share it". The application authorizes that action before it calls `cedar link` or `CreatePolicy`.

### Guardrails on templates

A template link grants whatever the application tells it to. Add a guardrail so an application bug can't grant the permission to the wrong kind of principal:

```cedar
@id("share-view")
permit (
  principal == ?principal,
  action == App::Action::"view",
  resource in ?resource
)
when { principal in App::UserGroup::"employees" };
```

A `when` clause in a template is legal as long as it contains no slot. This one validates at level 1. Verified: a link for `bob` is ALLOW while bob is in `employees` and DENY, with no determining policy, once he isn't. The alternative is a `forbid` that blocks the action for everyone outside the expected group. That covers every grant path at once, but it also overrides any rule-based `permit` for the same action.

Write **one template per kind of relationship** (a `Contributor` template, a `Reviewer` template), not one per grant. Individual-vs-group grants differ only in the operator: `principal == ?principal` for a user, `principal in ?principal` for a group. Expect few templates and many links — AVP caps templates per policy store at 40 (adjustable) and doesn't limit links at all. Needing dozens of templates is a modeling smell.

### The cost, stated plainly

Cedar's docs make this point twice, which is a signal:

> If you use the template approach, you tightly couple the policy store to the life-cycle management of your users. When you onboard a new user and assign them to a role, you must create template-linked policies for them. When that user changes roles, you must find those policies, archive them, and then create new template-linked policies.

And editing a template takes effect **immediately across every link** — removing an action from a template revokes it for every linked principal at once. That blast radius is the reason to keep templates narrow and per-relationship.

### Can `ListPolicies` be the share table? (AVP)

If the model runs on AWS Verified Permissions, template links are real API objects, so it's fair to ask whether [`ListPolicies`](https://docs.aws.amazon.com/verifiedpermissions/latest/apireference/API_ListPolicies.html) can serve the share-management UI — "who has access to this album", "shared with me", revoke — instead of keeping a shares table in your own database.

**Be precise rather than dismissive here.** It is tempting to assert that a policy store simply can't answer those questions; that's wrong, and the detail matters. `PolicyFilter` takes `policyType` (`STATIC` | `TEMPLATE_LINKED`), `principal`, `resource`, and `policyTemplateId` — all optional — so "every template-linked policy referencing this album" is a single documented call. And a `PolicyItem` returns the **slot bindings inline** (`principal`, `resource`, `actions`, `policyTemplateId`, `effect`, `createdDate`), so one page is enough to render share rows without an N× `GetPolicy` fan-out. Enumeration genuinely works.

The reasons not to put it in the request path are quotas and consistency, not capability:

- **Throughput.** `ListPolicies` is **10 requests/sec per policy store** against `IsAuthorized`'s **200** — the control plane is budgeted ~20× tighter than the data plane. With `maxResults` capped at **50**, the whole store tops out around 500 rows/sec, shared across every user and every admin tool. The quota is adjustable, but you'd be asking Service Quotas to let you use a management API as a query API.
- **Consistency.** AVP is explicitly *eventually consistent*: "It can take a few seconds for a new or changed element to propagate." There is no bound, no read-your-writes, and no documented ordering between a link becoming visible to `ListPolicies` and becoming effective in `IsAuthorized`. So a Share click can't reliably refresh the UI, and on revoke that window is security-relevant. Note too that `DeletePolicy` is idempotent and returns 200 for a policy that never existed, so a successful unshare doesn't confirm a grant was there.
- **Group shares probably need fan-out.** The docs only say the filter matches policies that "reference the specified principal" and never define *reference*. AVP doesn't store the entity hierarchy at all — parents arrive per authorization request — so a filter on `User::"alice"` almost certainly won't return a link bound to `Team::"design"` that alice belongs to. Treat this as **undocumented and worth testing** before relying on it; the likely consequence is resolving the user's groups yourself and issuing one call per group against that 10-rps budget.
- **The filter is coarse.** No `action` filter, no ordering, no count. You can't ask "shared with alice as *editor*", can't drive a sorted paginated list, and can't show "shared with 14 people" without a full scan.
- **Size per resource.** The quota that actually bites isn't a policy count — there is none — it's **200,000 bytes of policy per resource**. Each link costs the length of its principal and resource plus "a few hundred bytes" of overhead, which puts a single heavily-shared album in the low hundreds of shares before `CreatePolicy` starts returning `ServiceQuotaExceededException`. The per-(principal, resource) sub-limit is explicitly **not** increasable.

So: **`ListPolicies` is a good reconciliation, audit, and admin-tooling path, and a poor user-facing query path.** The shape AWS's own published patterns use is to keep the share list in your application database — which gives ordering, counts, filtering, strong consistency, and joins to user profiles for rendering — write the template link on share so AVP stays the authority for the *decision*, and enforce with `IsAuthorized`/`BatchIsAuthorized` plus caching. AWS's guidance for a "what can this user see" screen is to narrow with a database query first and then batch-authorize the survivors, and its reference document-sharing architecture keeps a DynamoDB metadata table as the system of record while using a template-linked policy per share for enforcement.

One honesty note worth carrying into any recommendation you give: **AWS never states anywhere that this is an anti-pattern.** The case rests on the published quotas and consistency language plus the absence of `ListPolicies` from AWS's own sharing walkthroughs. Quotas also change — cite them as "check the current quotas page", not as fixed truths.

### Slot rules

Verified against `cedar` 4.12.0, because these are the constraints a generated policy most often violates:

- Only `?principal` and `?resource` exist. There is **no `?action`** (`expected single entity uid, found template slot`).
- Slots appear in the **scope only** — never in `when`/`unless` (`found template slot ?principal in a 'when' clause`).
- Only on the right-hand side of `==` or `in`, including the combined `principal is App::User in ?principal`. A solitary `is` won't take a slot.
- The slot name must match its position: `principal in ?resource` is an error.
- A static (slotless) policy can't be linked; `cedar link` reports `expected a template, but a static policy was provided`.

### Validating and testing links

**Pass `-k` to `validate`, not just to `authorize`.** `cedar validate` type-checks each *link* individually, and a template that validates clean on its own can still produce an invalid link — binding `?principal` to an `Album`, say, yields `for policy 'bad-link', unable to find an applicable action given the policy scope constraints`. Validating the template alone passes and tells you nothing.

In `cedartests.json`, the `reason` array holds the **`link_id`**, not the template ID. Expecting `["viewPhoto-template"]` fails with `missing reason(s)`; expect `["JohnDoe-JaneVacation"]`. And remember a template alone authorizes nothing: the same request is ALLOW with `-k` and DENY without it, which makes a forgotten `-k` the most common false-negative in a templated model.

## Designing for validation level 1

Every authorization request needs entity data, and *someone* has to fetch it — your policy enforcement point, an entity-store query, or (with AWS Verified Permissions, which stores no entities) the caller assembling the `entities` list for each `IsAuthorized` call. The **validation level** bounds that work. A policy set that passes `cedar validate --level 1` gets the same decision from a *level-1 slice* as from the whole database, and a level-1 slice is just:

- the **principal** and the **resource** records (attributes plus all ancestors),
- any entities passed in **context** (they are request roots too),
- and nothing reached *through* their attributes.

That's one lookup per root, with no follow-up queries, which is why level 1 is the default target here (`scripts/cedar-check.sh` enforces `LEVEL=1`). Level 0 needs no entity data at all, but it forbids `in`, so it can't express groups; level 2 means every request may need a second round of lookups to follow references. The rules for what counts as a dereference are in `references/cli.md`.

The example project validates at level 1, fails at level 0, and its tests carry **only** the principal and resource — the slice — and still pass.

### Getting a level-2 rule down to level 1

When `validate --level 1` reports `this policy requires level 2`, the policy reads *through* a reference (`resource.owner.dept`, `resource.owner in App::Team::"x"`). Ways to remove the second hop, roughly in order of preference:

1. **Compare the reference instead of reading through it.** `resource.owner == principal` and `principal in resource.owner` are level 1; only `.attr` or `in` on the *referenced* entity costs a level. Often the rule meant identity all along.
2. **Move the relationship into the hierarchy.** "Docs owned by a member of team X" at level 2 (`resource.owner in Team::"x"`) is often better as "docs belonging to team X": make `Team` a parent of the `Doc` and write `resource in App::Team::"x"` — level 1, and it can move into the policy scope.
3. **Denormalize onto the root.** Copy the fact the policy needs onto the principal or resource (`resource.ownerDept` alongside `resource.owner`) and have the application write it whenever the source changes. The cost is a consistency obligation: a stale copy is a wrong decision, so say in a schema comment who keeps it current.
4. **Pass it as a context entity.** If the request already names the related entity (an assignment, a delegation, a session), put it in context; `context.assignment.holder == principal` is level 1 because context entities are roots. The slice must then include that entity, and the policy must check that it belongs to this principal (see "Roles that are limited in scope or time" above).
5. **Accept level 2 deliberately.** If none of these fit, keep the policy, run the gate with `LEVEL=2`, and add a schema or policy comment saying which policy needs it and why, so the extra fetch is a recorded decision rather than an accident.

Two things never work: **dereferencing an entity literal** (`App::User::"bob".dept` is rejected at every level; scope constraints like `principal in App::Group::"a"` are fine because the dereference is on `principal`) and putting a raw value in context *because* it's level 0 when the caller can forge it — anything in context is only as trustworthy as whoever builds the request.

### Slices and nested groups

`in` costs one level no matter how deep the hierarchy, *because the slice is expected to carry the full ancestor set*. With `alice → g1 → g2`, a slice holding only alice with `parents: [g1]` makes `principal in App::UserGroup::"g2"` DENY silently; list `[g1, g2]` directly on alice (or include g1's record). This is the "intermediate group" footgun above, and it's the main thing to get right when the PEP builds slices: fetch the transitive ancestors, not just the direct parents.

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
- Write the requirement in `EARS.md` before the policy, and give it a stable ID (`AR-4`). Carry that ID into the policy's `@id`, the test name, and the story heading, so a failing test names the requirement it broke. See `requirements.md`.
- Add a `run-tests` case for each rule **and its boundary** (the allow case and the deny case just past the threshold). Tests are the executable record of intent.
- Mirror those cases in `STORIES.md` as Given/When/Then scenarios with an Examples table (first column = `result`). It's the version a non-Cedar stakeholder can read and sign off on, and keeping the two in lockstep surfaces missing cases in either direction.
- Represent every group/role/album/parent as an actual entity in `cedarentities.json`, or `in` checks silently fail — including **intermediate** groups in a nested chain. (Enumerated entity types are the exception: they need no record.) Test entities are different: give each test only its level-1 slice, with ancestors flattened (see "Designing for validation level 1").
- Keep the policy set at validation level 1 unless a recorded reason says otherwise; check with `cedar validate --level 1` (the gate does this).
- Wrap the model in a namespace (`namespace PhotoApp { … }`) so types are qualified (`PhotoApp::User`); it matches production usage and avoids type-name collisions.
- Populate `cedarentities.json` with a small but realistic sample world (named users, groups, resources with real attributes), not throwaway placeholders — it makes probes and stories concrete.

## Data and enforcement are the application's job

Rule-based policies read data at evaluation time, and the policies themselves hold none of it. The application fetches the entities and attributes each request needs (memberships, relationship sets, hierarchy positions) and passes them in. With AWS Verified Permissions that means the `entities` list on every `IsAuthorized` call. Validation level 1 keeps that fetch to one lookup per root (see above).

Cedar and Verified Permissions are a **policy decision point**: they return ALLOW or DENY and enforce nothing. The application must act on the decision, including when it creates a discretionary grant.

## Checklist before you build

- [ ] Every requirement statement describes a single rule. Statements are grouped by resource and numbered (`AR-n`).
- [ ] Personas are groups on one `User` type, unless an identity can never hold or change to another persona.
- [ ] Each resource type has its container types and business-named actions. Creation actions apply to the container.
- [ ] Each hierarchy-or-attribute choice passed the test: does access to the container imply access to its contents?
- [ ] Each statement is classified as discretionary or rule-based, with a reason.
- [ ] Discretionary grants use templates with a guardrail. Granting is its own action with a rule-based policy.
- [ ] Optional attributes are guarded with `has`.
- [ ] Relationship attributes sit on the lower-cardinality side.
- [ ] Principals connect to hierarchies by attribute, not by membership.
- [ ] The application knows which entity data it supplies on each request, and the policy set validates at level 1.
- [ ] The application enforces the decisions it receives.
- [ ] Every statement maps to at least one policy and test, and every policy traces back to a statement (`scripts/cedar-review.sh`).

## A worked real-world model

The bundled `assets/example-project/` **is** a worked PhotoApp model — users,
groups, albums, photos with `labels`/`subjects`, a judging role as an enumerated
entity type, a private-photo `forbid`, context-conditional judging, and a
shared-album template. It demonstrates both membership branches side by side:
`UserGroup` as a plain entity (the Doe family, membership that changes) and
`Role` as an enum (`PhotoJudge`, a fixed set). Study it and its `EARS.md` /
`STORIES.md` when modeling richer hierarchies, `Set` attributes, and
context-based rules — the three documents are traced by `FR-`/`AR-` IDs, which
is the pattern to copy.

It is adapted from [`kevhak/sec402-code-talk`](https://github.com/kevhak/sec402-code-talk),
which additionally shows the same model driven through the **Cedar TypeScript SDK**
(`@cedar-policy/cedar-wasm`) with a `.test.ts` harness — useful when you need to
enforce the same policies from application code rather than the CLI. Its README
**Stories** section is the BDD source this skill's `STORIES.md` style follows.
