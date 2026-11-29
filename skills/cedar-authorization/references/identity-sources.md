# Principals from a JWT: OIDC and Cognito claim mapping

Read this when the principal's identity comes from a token rather than from
entity data you assemble yourself — i.e. when the model will run behind
[AWS Verified Permissions](https://docs.aws.amazon.com/verifiedpermissions/)
(AVP) with an identity source, or when the app has a JWT and you're deciding
which claims become schema attributes.

This matters for a local `cedar` project too. If the deployment target maps
claims into the principal, then the schema you author here must match that
mapping or the policies won't evaluate in production — and the mapping is not
something you can choose freely. Getting the claim names and the token type
right at schema-authoring time is much cheaper than discovering later that your
`principal.department` is actually `context.token.department`.

Sources: the AVP user guide pages on
[mapping OIDC tokens to schema](https://docs.aws.amazon.com/verifiedpermissions/latest/userguide/oidc-map-token-to-schema.html)
and
[mapping Cognito tokens to schema](https://docs.aws.amazon.com/verifiedpermissions/latest/userguide/cognito-map-token-to-schema.html).

## Ask these during the interview

Don't ask all of them — ask the ones whose answers you can't infer, and come
with a proposal. But the first three change the schema's shape, so resolve them
before writing entity types:

1. **Where do principals come from?** A local entity store you build, an OIDC
   provider, or a Cognito user pool? If there's no token in the picture, skip
   this file.
2. **ID token or access token?** This is the highest-leverage question, because
   it decides whether claims land on the **principal** or in the **context** —
   two different policy shapes. AVP makes you choose one per identity source and
   excludes the other, and the docs warn that "changing the token type requires
   significant effort to refactor your policies and schema."
3. **Which claim carries group/role membership, and what's it called?** Cognito
   fixes this to `cognito:groups`. For generic OIDC it's configurable and
   conventionally `groups`. This claim is special — see below.
4. **Which claim identifies the user?** Usually `sub`. Configurable for OIDC
   (`principalIdClaim`); not configurable for Cognito.
5. **Which other claims do policies need?** Get the exact spelling, including
   any `custom:` / `cognito:` prefix or a namespaced OIDC claim like
   `https://example.com/roles`. Ask for a sample decoded token if one exists —
   it answers 3, 4, and 5 at once and prevents invented claim names.
6. **Is the user entity type and prefix already fixed?** If an AVP policy store
   exists, the user and group entity types (`MyCorp::User`, `MyCorp::UserGroup`)
   and the entity ID prefix are already decided, and the schema must match.

## The mapping rule

Three destinations, and which one a claim takes depends on the token type:

| Claim | Destination | Referenced in a policy as |
| --- | --- | --- |
| the principal-ID claim (usually `sub`) | the principal entity's **ID** | `MyCorp::User::"<prefix>\|<sub>"` |
| the group claim (`cognito:groups` / configured `groupClaim`) | **parent entities** of the user | `principal in MyCorp::UserGroup::"<prefix>\|admins"` |
| every other claim, **ID token** | principal **attributes** | `principal.email`, `principal["custom:dept"]` |
| every other claim, **access token** | **context**, under a record named `token` | `context.token.scope` |

The group claim is the exception to attribute mapping in both token types: its
contents become hierarchy parents, never an attribute. That is why
IdP-backed RBAC is a natural fit for Cedar's `in` operator, and it's the
mechanical reason behind the guidance in `modeling.md` — the groups claim
*already* arrives as a hierarchy, so modeling roles as a `role` string attribute
means throwing away the shape the IdP handed you.

AVP's docs are explicit that referencing a group requires `in`: "when
referencing a group in the principal, you must use the `in` operator for the
policy to be evaluated correctly." A `principal == MyCorp::UserGroup::"…"` will
simply never match.

RBAC needs **no** schema attributes at all — mapping a user entity type and a
group entity type is enough to write group policies. Attributes are what you add
to get ABAC on top.

## Entity IDs are prefixed

Both user and group entity IDs are constructed as `<prefix>|<name>`, and the
`|` is part of the ID string:

- **Cognito**: the prefix is the user pool ID, and is not configurable —
  `MyCorp::User::"us-east-1_EXAMPLE|a1b2c3d4-5678-90ab-cdef-EXAMPLE11111"`,
  `MyCorp::UserGroup::"us-east-1_EXAMPLE|admins"`.
- **OIDC**: the prefix is the configured `entityIdPrefix`, or (for console-created
  stores) the issuer host — `MyCorp::User::"MyOIDCProvider|Carlos"`.

When you build a sample world in `cedarentities.json` for a model that will run
behind an identity source, use these prefixed IDs. A test suite written against
bare `User::"alice"` will pass locally and then match nothing in production.

## Claim names that aren't valid Cedar attribute names

Nothing is rewritten or escaped. The claim name becomes the attribute name
verbatim — including `:`, `-`, and `.` — and you reach it with **bracket
notation** instead of a dot. Per the AVP docs, `_` is the only non-alphanumeric
character that works with dot access.

```cedarschema
namespace MyCorp {
  entity UserGroup;
  entity User in [UserGroup] = {
    "sub": String,
    "cognito:username"?: String,
    "custom:department"?: String,
    "email"?: String,
    "email_verified"?: Bool
  };
  entity Report;
  action "view" appliesTo {
    principal: [User], resource: [Report],
    context: { "ip-address"?: String }
  };
}
```

```cedar
@id("finance-reports")
permit (
  principal in MyCorp::UserGroup::"us-east-1_EXAMPLE|finance",
  action == MyCorp::Action::"view",
  resource is MyCorp::Report
)
when { principal has "custom:department" && principal["custom:department"] == "Finance" }
when { principal has email_verified && principal.email_verified }
when { context has "ip-address" && context["ip-address"] like "192.0.2.*" };
```

Both the quoted schema keys and the bracket accesses validate cleanly in the
`cedar` CLI, so you can develop and test this locally exactly as written.

Two traps:

- **Make claim-derived attributes optional** (`?`) and guard them with `has`.
  AVP marks no identity-source attribute as required, precisely so that a
  missing claim doesn't fail the whole request. If you declare them required in
  your schema, you've made every policy depend on every claim being present.
- **Cognito's legacy "dot notation"** (`principal.cognito.username`, modeling
  the prefix as a nested record) still works for Cognito only, but AWS now
  recommends bracket notation, and dot notation is **not** available for any
  other OIDC provider. Prefer brackets. Also avoid minting claims literally
  named `cognito`, `custom`, or `dev` — they collide with the prefix handling
  and fail the request.

## Access tokens put claims in the context

With an access token, non-group claims arrive under `context.token.*`, not on
the principal. `scope` is a `Set<String>`, so test it with `.contains`:

```cedarschema
namespace MyCorp {
  type TokenContext = {
    "token": { "scope": Set<String>, "client_id": String }
  };
  entity UserGroup;
  entity User in [UserGroup];
  entity Report;
  action "view" appliesTo {
    principal: [User], resource: [Report], context: TokenContext
  };
}
```

```cedar
@id("scoped-read")
permit (
  principal in MyCorp::UserGroup::"us-east-1_EXAMPLE|readers",
  action == MyCorp::Action::"view",
  resource is MyCorp::Report
)
when { context.token.scope.contains("reports.read") };
```

In AVP this is a `commonTypes` record named `token` referenced from each action's
`appliesTo.context`; the `type TokenContext = { … }` common type above is the
human-syntax equivalent, and it's worth using so the shape is declared once
rather than copied into every action.

Note the asymmetry when choosing a token type: groups are present in **both**
token types, so RBAC works either way. The access token adds OAuth scopes;
the ID token is what carries user attributes like `email` and `custom:*`. So
**RBAC + scopes → access token; ABAC on user attributes → ID token.**

## Things the AWS docs do not settle

Don't assert these; check against the actual token or policy store:

- Whether `sub`, `iss`, `aud`, `exp`, and `token_use` are also exposed as
  principal attributes. Only `aud` appears used that way in an AWS example.
- Whether a space-delimited `scope` string is split into the `Set<String>` the
  schema declares. The schema and the policy examples imply it; no page says so.
- The prose rule for building group entity IDs — `<prefix>|<groupName>` is
  consistent across every AWS example but is never stated, and one page's
  generic template omits the prefix.
- Whether enumerated entity types (`modeling.md`) are available in a given AVP
  policy store, which tracks a specific Cedar language version.

You can check several of these locally. `scripts/avp-check.sh --token` (see
`aws-emulator.md`) creates a Cognito pool on the AWS Emulator and authorizes
with real ID tokens. There, principals are `"<poolId>|<sub>"`, groups are
`"<poolId>|<group>"`, and `aud` and `cognito:username` arrive as claims. That's
emulator behavior, which is useful evidence, but it's not a statement about
the managed service.

Two AVP constraints worth knowing because they bound the design:

- With `IsAuthorizedWithToken`, you **cannot** supply principal or group entity
  data alongside the token — the principal's whole hierarchy comes from the
  token's claims. If some roles aren't in the IdP, you need `IsAuthorized` and
  must build the entity slice yourself.
- AVP caps **transitive parents per principal at 100** (not adjustable), counting
  direct and indirect parents. Deeply nested group graphs can hit this.
