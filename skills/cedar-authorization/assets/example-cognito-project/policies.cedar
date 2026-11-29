// AR-1: a document's owner may view and edit it (but not delete it; FR-4)
@id("Document-owner")
permit (
  principal is DocShare::User,
  action in
    [DocShare::Action::"viewDocument", DocShare::Action::"editDocument"],
  resource is DocShare::Document
)
when { resource.owner == principal };

// AR-2: members of the editors group may view and edit any document
@id("Editors-edit")
permit (
  principal in DocShare::UserGroup::"us-east-1_EXAMPLE|editors",
  action in
    [DocShare::Action::"viewDocument", DocShare::Action::"editDocument"],
  resource is DocShare::Document
);

// AR-3: members of the admins group may view, edit, and delete any document
@id("Admins-all")
permit (
  principal in DocShare::UserGroup::"us-east-1_EXAMPLE|admins",
  action,
  resource is DocShare::Document
);

// AR-4: a user whose profile has a department may view that department's
// documents. `custom:department` is a Cognito custom attribute, so it is
// optional, guarded with `has`, and read with brackets.
@id("Same-department-view")
permit (
  principal is DocShare::User,
  action == DocShare::Action::"viewDocument",
  resource is DocShare::Document
)
when
{
  principal has "custom:department" &&
  principal["custom:department"] == resource.department
};

// AR-5: nobody may edit or delete a locked document, not even its owner or an
// admin (forbid overrides every permit)
@id("Locked-no-change")
forbid (
  principal,
  action in
    [DocShare::Action::"editDocument", DocShare::Action::"deleteDocument"],
  resource is DocShare::Document
)
when { resource.locked };
