# Authorization model review

Generated from `cedartests.json` by `cedar-review.sh` — do not edit by hand.

- schema: `photoapp.cedarschema`, policies: `policies.cedar`, links: `cedartemplatelinks.json`
- tests: 17
- lowest passing validation level: **1** (target: 1)

## Decision matrix

| # | req | result | principal | action | resource | context | entity data | determined by |
| - | --- | ------ | --------- | ------ | -------- | ------- | ----------- | ------------- |
| 1 | AR-4 | ALLOW | User::JaneDoe | Action::viewPhoto | Photo::JohnDoe.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::JohnDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JohnDoe} | DoeFamily-DoePhotos |
| 2 | AR-4 | ALLOW | User::JohnDoe | Action::viewPhoto | Photo::JaneDoe.jpg | — | **User::JohnDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | DoeFamily-DoePhotos |
| 3 | FR-10 | DENY | User::JorgeSouza | Action::viewPhoto | Photo::JaneDoe.jpg | — | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | (default deny) |
| 4 | AR-1 | ALLOW | User::JaneDoe | Action::viewPhoto | Photo::JaneDoe.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | DoeFamily-DoePhotos, Photo-owner |
| 5 | AR-2 | ALLOW | User::JaneDoe | Action::editPhoto | Photo::JaneDoe.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | Photo-owner |
| 6 | AR-3 | ALLOW | User::JaneDoe | Action::deletePhoto | Photo::JaneDoe.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | Photo-owner |
| 7 | FR-10 | DENY | User::JohnDoe | Action::editPhoto | Photo::JaneDoe.jpg | — | **User::JohnDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | (default deny) |
| 8 | FR-10 | DENY | User::JohnDoe | Action::deletePhoto | Photo::JaneDoe.jpg | — | **User::JohnDoe** in [UserGroup::DoeFamily]<br>**Photo::JaneDoe.jpg** in [Application::PhotoApp, Album::DoePhotos] {labels: [], owner: User::JaneDoe} | (default deny) |
| 9 | AR-6 | ALLOW | User::JaneDoe | Action::viewPhoto | Photo::nightclub.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::nightclub.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [private], owner: User::JaneDoe} | Photo-owner |
| 10 | AR-6 | DENY | User::JohnDoe | Action::viewPhoto | Photo::nightclub.jpg | — | **User::JohnDoe** in [UserGroup::DoeFamily]<br>**Photo::nightclub.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [private], owner: User::JaneDoe} | Photo-labels-private |
| 11 | AR-1 | ALLOW | User::JaneDoe | Action::viewPhoto | Photo::sunset.jpg | — | **User::JaneDoe** in [UserGroup::DoeFamily]<br>**Photo::sunset.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [contest], owner: User::JaneDoe} | Photo-owner |
| 12 | AR-5 | ALLOW | User::JohnDoe | Action::viewPhoto | Photo::sunset.jpg | — | **User::JohnDoe** in [UserGroup::DoeFamily]<br>**Photo::sunset.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [contest], owner: User::JaneDoe} | JohnDoe-JaneVacation |
| 13 | AR-7 | ALLOW | User::JorgeSouza | Action::viewPhoto | Photo::sunset.jpg | {judgingSession: true} | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::sunset.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [contest], owner: User::JaneDoe} | PhotoJudge |
| 14 | AR-7 | DENY | User::JorgeSouza | Action::viewPhoto | Photo::sunset.jpg | {judgingSession: false} | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::sunset.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [contest], owner: User::JaneDoe} | (default deny) |
| 15 | AR-8 | ALLOW | User::JorgeSouza | Action::viewPhoto | Photo::Judges.jpg | — | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::Judges.jpg** in [Application::PhotoApp] {labels: [], owner: User::JohnDoe, subjects: [User::JorgeSouza]} | Photo-subjects |
| 16 | AR-6 | DENY | User::JorgeSouza | Action::viewPhoto | Photo::nightclub.jpg | — | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::nightclub.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [private], owner: User::JaneDoe} | Photo-labels-private |
| 17 | AR-7 | DENY | User::JorgeSouza | Action::viewPhoto | Photo::sunset.jpg | — | **User::JorgeSouza** in [Role::PhotoJudge]<br>**Photo::sunset.jpg** in [Application::PhotoApp, Album::JaneVacation] {labels: [contest], owner: User::JaneDoe} | (default deny) |

## Coverage by requirement

| req | ALLOW tests | DENY tests |
| --- | ----------- | ---------- |
| AR-1 | 2 | 0 |
| AR-2 | 1 | 0 |
| AR-3 | 1 | 0 |
| AR-4 | 2 | 0 |
| AR-5 | 1 | 0 |
| AR-6 | 1 | 2 |
| AR-7 | 1 | 2 |
| AR-8 | 1 | 0 |
| FR-10 | 0 | 3 |

## Traceability checks

- WARN AR-1 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-2 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-3 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-4 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-5 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-8 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- no traceability errors

