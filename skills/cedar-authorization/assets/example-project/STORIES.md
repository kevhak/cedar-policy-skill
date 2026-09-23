# Access stories — PhotoApp

Human-readable spec of who may do what. Each story is Given/When/Then; the
Examples table's first column is the expected `result` (ALLOW/DENY), and each row
corresponds to a case in `cedartests.json`. This mirrors the model in
[`kevhak/sec402-code-talk`](https://github.com/kevhak/sec402-code-talk).

Entities: users **JaneDoe**/**JohnDoe** (in group `DoeFamily`), **JorgeSouza**
(in role `PhotoJudge`); photos in albums `DoePhotos` and `JaneVacation`; a photo
carries `owner`, optional `subjects`, and `labels` (e.g. `private`, `contest`).

## Story: family album members can view its photos (RBAC via a template link)

Given a user in `DoeFamily` and a photo in the `DoePhotos` album
When they view it
Then access is allowed (granted by the `DoeFamily-DoePhotos` template link)

| result | User       | in group  | Photo       | album     |
| ------ | ---------- | --------- | ----------- | --------- |
| ALLOW  | JaneDoe    | DoeFamily | JohnDoe.jpg | DoePhotos |
| ALLOW  | JohnDoe    | DoeFamily | JaneDoe.jpg | DoePhotos |
| DENY   | JorgeSouza | —         | JaneDoe.jpg | DoePhotos |

## Story: owners have full control of their own photos

Given a photo owned by a user
When that user views, edits, or deletes it
Then access is allowed; a non-owner gets view-only at most (no edit/delete)

| result | User    | Action | Photo       | owner   |
| ------ | ------- | ------ | ----------- | ------- |
| ALLOW  | JaneDoe | view   | JaneDoe.jpg | JaneDoe |
| ALLOW  | JaneDoe | edit   | JaneDoe.jpg | JaneDoe |
| ALLOW  | JaneDoe | delete | JaneDoe.jpg | JaneDoe |
| DENY   | JohnDoe | edit   | JaneDoe.jpg | JaneDoe |
| DENY   | JohnDoe | delete | JaneDoe.jpg | JaneDoe |

## Story: private photos are hidden from everyone but the owner (forbid wins)

Given a photo labeled `private`
When someone who is not the owner tries to view it
Then access is denied — even if another policy would have granted it

| result | User    | Photo         | private | owner   | note                         |
| ------ | ------- | ------------- | ------- | ------- | ---------------------------- |
| ALLOW  | JaneDoe | nightclub.jpg | yes     | JaneDoe | owner is exempt              |
| DENY   | JohnDoe | nightclub.jpg | yes     | JaneDoe | album grant overridden       |
| DENY   | Jorge…  | nightclub.jpg | yes     | JaneDoe | not owner/subject            |

## Story: an album can be shared with a specific user (template link)

Given the `JohnDoe-JaneVacation` template link
When JohnDoe views a (non-private) photo in `JaneVacation`
Then access is allowed

| result | User    | Photo      | album        | private |
| ------ | ------- | ---------- | ------------ | ------- |
| ALLOW  | JaneDoe | sunset.jpg | JaneVacation | no      |
| ALLOW  | JohnDoe | sunset.jpg | JaneVacation | no      |

## Story: people pictured in a photo can view it (ABAC over a Set)

Given a photo whose `subjects` set contains a user
When that user views it
Then access is allowed

| result | User       | Photo      | subjects contains |
| ------ | ---------- | ---------- | ----------------- |
| ALLOW  | JorgeSouza | Judges.jpg | JorgeSouza        |

## Story: a judge can view contest photos only during a judging session (context)

Given a user in role `PhotoJudge` and a photo labeled `contest`
When they view it
Then access is allowed only if `context.judgingSession` is true

| result | User       | role      | Photo      | label   | judgingSession |
| ------ | ---------- | --------- | ---------- | ------- | -------------- |
| ALLOW  | JorgeSouza | PhotoJudge| sunset.jpg | contest | true           |
| DENY   | JorgeSouza | PhotoJudge| sunset.jpg | contest | false          |
| DENY   | JorgeSouza | PhotoJudge| sunset.jpg | contest | (absent)       |
