# Authorization model review

Generated from `cedartests.json` by `cedar-review.sh` — do not edit by hand.

- schema: `docshare.cedarschema`, policies: `policies.cedar`, links: `none`
- tests: 15
- lowest passing validation level: **1** (target: 1)

## Decision matrix

| # | req | result | principal | action | resource | context | entity data | determined by |
| - | --- | ------ | --------- | ------ | -------- | ------- | ----------- | ------------- |
| 1 | AR-1 | ALLOW | User::us-east-1_EXAMPLE\|dave | Action::viewDocument | Document::notes.txt | — | **User::us-east-1_EXAMPLE\|dave**<br>**Document::notes.txt** {owner: User::us-east-1_EXAMPLE\|dave, department: Engineering, locked: false} | Document-owner |
| 2 | AR-1 | ALLOW | User::us-east-1_EXAMPLE\|dave | Action::editDocument | Document::notes.txt | — | **User::us-east-1_EXAMPLE\|dave**<br>**Document::notes.txt** {owner: User::us-east-1_EXAMPLE\|dave, department: Engineering, locked: false} | Document-owner |
| 3 | FR-4 | DENY | User::us-east-1_EXAMPLE\|dave | Action::deleteDocument | Document::notes.txt | — | **User::us-east-1_EXAMPLE\|dave**<br>**Document::notes.txt** {owner: User::us-east-1_EXAMPLE\|dave, department: Engineering, locked: false} | (default deny) |
| 4 | FR-4 | DENY | User::us-east-1_EXAMPLE\|dave | Action::viewDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|dave**<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | (default deny) |
| 5 | AR-2 | ALLOW | User::us-east-1_EXAMPLE\|alice | Action::viewDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|alice** in [UserGroup::us-east-1_EXAMPLE\|editors] {email: alice@example.com}<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | Editors-edit |
| 6 | AR-2 | ALLOW | User::us-east-1_EXAMPLE\|alice | Action::editDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|alice** in [UserGroup::us-east-1_EXAMPLE\|editors] {email: alice@example.com}<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | Editors-edit |
| 7 | FR-4 | DENY | User::us-east-1_EXAMPLE\|alice | Action::deleteDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|alice** in [UserGroup::us-east-1_EXAMPLE\|editors] {email: alice@example.com}<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | (default deny) |
| 8 | AR-3 | ALLOW | User::us-east-1_EXAMPLE\|carol | Action::deleteDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|carol** in [UserGroup::us-east-1_EXAMPLE\|admins]<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | Admins-all |
| 9 | AR-3 | ALLOW | User::us-east-1_EXAMPLE\|carol | Action::viewDocument | Document::notes.txt | — | **User::us-east-1_EXAMPLE\|carol** in [UserGroup::us-east-1_EXAMPLE\|admins]<br>**Document::notes.txt** {owner: User::us-east-1_EXAMPLE\|dave, department: Engineering, locked: false} | Admins-all |
| 10 | AR-4 | ALLOW | User::us-east-1_EXAMPLE\|bob | Action::viewDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|bob** {custom:department: Finance}<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | Same-department-view |
| 11 | AR-4 | DENY | User::us-east-1_EXAMPLE\|bob | Action::viewDocument | Document::notes.txt | — | **User::us-east-1_EXAMPLE\|bob** {custom:department: Finance}<br>**Document::notes.txt** {owner: User::us-east-1_EXAMPLE\|dave, department: Engineering, locked: false} | (default deny) |
| 12 | AR-4 | DENY | User::us-east-1_EXAMPLE\|bob | Action::editDocument | Document::budget.xlsx | — | **User::us-east-1_EXAMPLE\|bob** {custom:department: Finance}<br>**Document::budget.xlsx** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: false} | (default deny) |
| 13 | AR-5 | DENY | User::us-east-1_EXAMPLE\|carol | Action::deleteDocument | Document::audit-2025.pdf | — | **User::us-east-1_EXAMPLE\|carol** in [UserGroup::us-east-1_EXAMPLE\|admins]<br>**Document::audit-2025.pdf** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: true} | Locked-no-change |
| 14 | AR-5 | DENY | User::us-east-1_EXAMPLE\|alice | Action::editDocument | Document::audit-2025.pdf | — | **User::us-east-1_EXAMPLE\|alice** in [UserGroup::us-east-1_EXAMPLE\|editors] {email: alice@example.com}<br>**Document::audit-2025.pdf** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: true} | Locked-no-change |
| 15 | AR-5 | ALLOW | User::us-east-1_EXAMPLE\|alice | Action::viewDocument | Document::audit-2025.pdf | — | **User::us-east-1_EXAMPLE\|alice** in [UserGroup::us-east-1_EXAMPLE\|editors] {email: alice@example.com}<br>**Document::audit-2025.pdf** {owner: User::us-east-1_EXAMPLE\|carol, department: Finance, locked: true} | Editors-edit |

## Coverage by requirement

| req | ALLOW tests | DENY tests |
| --- | ----------- | ---------- |
| AR-1 | 2 | 0 |
| AR-2 | 2 | 0 |
| AR-3 | 2 | 0 |
| AR-4 | 1 | 2 |
| AR-5 | 1 | 2 |
| FR-4 | 0 | 3 |

## Traceability checks

- WARN AR-1 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-2 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- WARN AR-3 has only ALLOW tests — confirm its boundary is covered (possibly under another ID, e.g. FR-10 default deny)
- no traceability errors

