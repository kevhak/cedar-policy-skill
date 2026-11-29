# DocShare Authorization Requirements (EARS)

Requirements for a document-sharing application whose users sign in through the
organization's identity provider (an Amazon Cognito user pool), written using the
[Easy Approach to Requirements Syntax (EARS)](https://alistairmavin.com/ears/).
Implementation-neutral: no entity types, no policy language.

## The application

Users view, edit, and delete documents. Each document has an owner, belongs to a
department, and can be locked. Users belong to groups managed in the identity
provider, and a user's profile there may record their department.

## Feature requirements

- **FR-1:** THE SYSTEM SHALL identify every actor as a user signed in through the organization's identity provider.
- **FR-2:** THE SYSTEM SHALL take a user's group memberships from the identity provider.
- **FR-3:** THE SYSTEM SHALL support three actions on a document: view, edit, and delete.
- **FR-4:** THE SYSTEM SHALL deny any request that no requirement below allows.

## Authorization requirements

- **AR-1:** WHEN a user views or edits a document they own, THE SYSTEM SHALL allow it.
- **AR-2:** WHEN a member of the editors group views or edits any document, THE SYSTEM SHALL allow it.
- **AR-3:** WHEN a member of the admins group views, edits, or deletes any document, THE SYSTEM SHALL allow it.
- **AR-4:** WHERE a user's profile records a department, WHEN the user views a document of that department, THE SYSTEM SHALL allow it.
- **AR-5:** IF a document is locked, THEN THE SYSTEM SHALL deny every edit and delete of it, including by its owner and by admins.
