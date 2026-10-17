// AR-1/AR-2/AR-3: allow resource.owner full access to Photos
@id("Photo-owner")
permit (
  principal is PhotoApp::User,
  action in
    [PhotoApp::Action::"viewPhoto",
     PhotoApp::Action::"editPhoto",
     PhotoApp::Action::"deletePhoto"],
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.owner == principal };

// AR-6: deny access to private Photos from non-owner (forbid overrides any grant)
@id("Photo-labels-private")
forbid (
  principal is PhotoApp::User,
  action,
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.labels.contains("private") }
unless { resource.owner == principal };

// AR-8: allow the users listed in a Photo's subjects to view it
@id("Photo-subjects")
permit (
  principal is PhotoApp::User,
  action == PhotoApp::Action::"viewPhoto",
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource has subjects && resource.subjects.contains(principal) };

// AR-7: conditionally allow PhotoJudge to view "contest" Photos
// Role is an enum entity type, so a typo here (PhotoJudg) fails cedar validate.
@id("PhotoJudge")
permit (
  principal in PhotoApp::Role::"PhotoJudge",
  action == PhotoApp::Action::"viewPhoto",
  resource in PhotoApp::Application::"PhotoApp"
)
when { resource.labels.contains("contest") }
when { context has judgingSession && context.judgingSession == true };

// AR-4/AR-5: share an album with a group or an individual user. One template,
// many links (see cedartemplatelinks.json) -- the grant exists only as a
// permission, which is what makes a template the right tool here.
@id("viewPhoto-template")
permit (
  principal in ?principal,
  action == PhotoApp::Action::"viewPhoto",
  resource in ?resource
);
