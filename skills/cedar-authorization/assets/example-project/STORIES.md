# Access stories — PhotoApp

Human-readable spec of who may do what. Each story is Given/When/Then and cites
the requirement from [`EARS.md`](EARS.md) it realizes; the Examples table's first
column is the expected `result` (ALLOW/DENY), and each row corresponds to a case
in `cedartests.json` carrying the same requirement ID in its test name. This
mirrors the model in
[`kevhak/sec402-code-talk`](https://github.com/kevhak/sec402-code-talk).

Entities: users **JaneDoe**/**JohnDoe** (in group `DoeFamily`), **JorgeSouza**
(in role `PhotoJudge`); photos in albums `DoePhotos` and `JaneVacation`; a photo
carries `owner`, optional `subjects`, and `labels` (e.g. `private`, `contest`).
Each test gives the engine only the requesting user and the photo (the level-1
slice), so the table columns are exactly the data that decided the case.
[`REVIEW.md`](REVIEW.md) is the same suite rendered by `cedar-review.sh`.

`UserGroup` is a plain entity type because membership changes at runtime (FR-2);
`Role` is an enumerated entity type (`enum ["PhotoJudge"]`) because the set of
role names is fixed (FR-3), which makes a misspelled role a `cedar validate`
error rather than a silent DENY.

## Story (AR-4): family album members can view its photos (RBAC via a template link)

Given a user in `DoeFamily` and a photo in the `DoePhotos` album
When they view it
Then access is allowed (granted by the `DoeFamily-DoePhotos` template link)

| result | User       | in group  | Photo       | album     |
| ------ | ---------- | --------- | ----------- | --------- |
| ALLOW  | JaneDoe    | DoeFamily | JohnDoe.jpg | DoePhotos |
| ALLOW  | JohnDoe    | DoeFamily | JaneDoe.jpg | DoePhotos |
| DENY   | JorgeSouza | —         | JaneDoe.jpg | DoePhotos |

The DENY row is FR-10 (default deny): no grant applies to JorgeSouza here.

## Story (AR-1, AR-2, AR-3): owners have full control of their own photos

Given a photo owned by a user
When that user views, edits, or deletes it
Then access is allowed; a non-owner gets view-only at most (no edit/delete)

| result | User    | Action | Photo       | owner   | requirement |
| ------ | ------- | ------ | ----------- | ------- | ----------- |
| ALLOW  | JaneDoe | view   | JaneDoe.jpg | JaneDoe | AR-1        |
| ALLOW  | JaneDoe | edit   | JaneDoe.jpg | JaneDoe | AR-2        |
| ALLOW  | JaneDoe | delete | JaneDoe.jpg | JaneDoe | AR-3        |
| DENY   | JohnDoe | edit   | JaneDoe.jpg | JaneDoe | FR-10       |
| DENY   | JohnDoe | delete | JaneDoe.jpg | JaneDoe | FR-10       |

## Story (AR-6): private photos are hidden from everyone but the owner (forbid wins)

Given a photo labeled `private`
When someone who is not the owner tries to view it
Then access is denied — even if another policy would have granted it

| result | User       | Photo         | private | owner   | note                   |
| ------ | ---------- | ------------- | ------- | ------- | ---------------------- |
| ALLOW  | JaneDoe    | nightclub.jpg | yes     | JaneDoe | owner is exempt        |
| DENY   | JohnDoe    | nightclub.jpg | yes     | JaneDoe | album grant overridden |
| DENY   | JorgeSouza | nightclub.jpg | yes     | JaneDoe | not owner/subject      |

## Story (AR-5): an album can be shared with a specific user (template link)

Given the `JohnDoe-JaneVacation` template link
When JohnDoe views a (non-private) photo in `JaneVacation`
Then access is allowed

| result | User    | Photo      | album        | private |
| ------ | ------- | ---------- | ------------ | ------- |
| ALLOW  | JaneDoe | sunset.jpg | JaneVacation | no      |
| ALLOW  | JohnDoe | sunset.jpg | JaneVacation | no      |

(The JaneDoe row is AR-1 — she owns the photo — and is listed here to show the
album grant isn't what she relies on.)

## Story (AR-8): people pictured in a photo can view it (ABAC over a Set)

Given a photo whose `subjects` set contains a user
When that user views it
Then access is allowed

| result | User       | Photo      | subjects contains |
| ------ | ---------- | ---------- | ----------------- |
| ALLOW  | JorgeSouza | Judges.jpg | JorgeSouza        |

## Story (AR-7): a judge can view contest photos only during a judging session (context)

Given a user in role `PhotoJudge` and a photo labeled `contest`
When they view it
Then access is allowed only if `context.judgingSession` is true

| result | User       | role      | Photo      | label   | judgingSession |
| ------ | ---------- | --------- | ---------- | ------- | -------------- |
| ALLOW  | JorgeSouza | PhotoJudge| sunset.jpg | contest | true           |
| DENY   | JorgeSouza | PhotoJudge| sunset.jpg | contest | false          |
| DENY   | JorgeSouza | PhotoJudge| sunset.jpg | contest | (absent)       |
