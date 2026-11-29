# Access stories — DocShare

Human-readable spec of who may do what, one row per case in `cedartests.json`.
Each story cites its requirement in [`EARS.md`](EARS.md).

Principals come from Amazon Cognito ID tokens, so user and group IDs carry the
user pool prefix (`us-east-1_EXAMPLE|alice`, `us-east-1_EXAMPLE|editors`), groups
arrive from `cognito:groups` as parents, and the `custom:department` claim is an
optional attribute read with brackets. Users: **alice** (editors), **bob**
(department Finance), **carol** (admins), **dave** (no groups). Documents:
`budget.xlsx` (Finance, owner carol), `notes.txt` (Engineering, owner dave),
`audit-2025.pdf` (Finance, owner carol, locked).

`scripts/avp-check.sh --token` replays these cases through Cognito and
`IsAuthorizedWithToken`; the AR-4 rows are skipped there while the AWS Emulator's
ID tokens omit `custom:*` claims.

## Story (AR-1): owners may view and edit their own documents

Given a user who owns a document
When they view or edit it
Then access is allowed; deleting it is not (FR-4)

| result | User | Document    | owner | action |
| ------ | ---- | ----------- | ----- | ------ |
| ALLOW  | dave | notes.txt   | dave  | view   |
| ALLOW  | dave | notes.txt   | dave  | edit   |
| DENY   | dave | notes.txt   | dave  | delete |
| DENY   | dave | budget.xlsx | carol | view   |

## Story (AR-2): editors may view and edit any document

Given a user in the `editors` group
When they view or edit any document
Then access is allowed; deleting is not (FR-4)

| result | User  | in group | Document    | action |
| ------ | ----- | -------- | ----------- | ------ |
| ALLOW  | alice | editors  | budget.xlsx | view   |
| ALLOW  | alice | editors  | budget.xlsx | edit   |
| DENY   | alice | editors  | budget.xlsx | delete |

## Story (AR-3): admins may do anything to any document

Given a user in the `admins` group
When they view, edit, or delete a document
Then access is allowed

| result | User  | in group | Document    | action |
| ------ | ----- | -------- | ----------- | ------ |
| ALLOW  | carol | admins   | budget.xlsx | delete |
| ALLOW  | carol | admins   | notes.txt   | view   |

## Story (AR-4): users may view their own department's documents

Given a user whose profile records a department
When they view a document of that department
Then access is allowed; other departments and edits are denied

| result | User | custom:department | Document    | department  | action |
| ------ | ---- | ----------------- | ----------- | ----------- | ------ |
| ALLOW  | bob  | Finance           | budget.xlsx | Finance     | view   |
| DENY   | bob  | Finance           | notes.txt   | Engineering | view   |
| DENY   | bob  | Finance           | budget.xlsx | Finance     | edit   |

## Story (AR-5): locked documents cannot be changed by anyone

Given a locked document
When anyone edits or deletes it
Then access is denied, even for its owner or an admin; viewing is unaffected

| result | User  | in group | Document       | owner | action |
| ------ | ----- | -------- | -------------- | ----- | ------ |
| DENY   | carol | admins   | audit-2025.pdf | carol | delete |
| DENY   | alice | editors  | audit-2025.pdf | carol | edit   |
| ALLOW  | alice | editors  | audit-2025.pdf | carol | view   |
