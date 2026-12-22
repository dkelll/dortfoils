---
name: sgv-comm
description: Southwest Gives (SGV) in the comm org (~/Projects/comm-org, SGV_* Apex and sgv* LWC, swm* Experience site components). Use for business-facing and customer-facing SGV actions - nonprofit applications, IndividualApplication, partner invitations, the SGV Experience site and portal in the comm org.
---

# SGV (Southwest Gives) - comm org

SGV in the comm org covers business and customer actions (nonprofits, partners, applications). Employee actions are the other half, in the employee org: see `sgv-emp`.
Org aliases (dev/qa/uat/prod): `dev-sgv-comm` / `qa-commdata` / `uat-commdata` / `prod-communities` (same orgs as BOD; `kiro-project show sgv-comm`).
Repo: `~/Projects/comm-org`, shared with BOD. Code prefixes: `SGV_` (98 Apex classes, 16 objects), `sgv*` LWC (36), `swm*` LWC (44, Experience site and navigation), `heart*` (9).
Data quality: prod is the source of truth (read-only). UAT has good data. Dev and QA are unreliable.
BOD and SGV share this repo and Gearset pipeline. Ask the user which project a story belongs to when the story does not say.

Maintenance: free to edit (see `sf-base.md`, "Knowledge").

## Facts (Source: previous bod-dev prompt; carried over, not re-verified against the org)
- **`Account.SGV_Nearest_Station__c`**: the API name says "Nearest Station" but the label reads "Southwest Gives Closest City". It is a lookup to the standard `Location` object (the nearest SWA station), not free text. The name/label mismatch is a trap when working from the UI label.
- **`IndividualApplication` status `Invited` cannot be set by a direct field edit.** The `SGV_Only_Allow_Invite_Email_IA` validation rule requires the "Invite Partner" button. Data Loader or manual status edits are blocked.
- **Shared with BOD:** the Case / IndividualApplication linkage (`ApplicationCaseId`), the Charitable Case status graph, and the org trigger framework (`ORG_TriggerContext`, `ORG_Control_<Object>__c` kill switches) are documented in the `bod` skill. `SGV_IndividualApplicationHandler` is covered by BOD tests (see the Gearset test selection there).

## Experience site and OmniScripts (Source: verified in dev-sgv-comm)
- **Application OmniScripts** run on the Southwest Gives site through `runtime_omnistudio:omniscript` (site pages such as `/s/leadership-giving?ContextId=<IndividualApplication Id>`). The application record type maps to its page through `SGV_ApplicationToOmniScript` custom metadata (`SGV_Page_Name__c`). Dev site host: `dev.southwestgives.com`.
- **Deploying an active OmniScript's `.os-meta.xml` with the Metadata API recompiles it** (`OmniProcessCompilation` is rewritten seconds after the deploy) and the site serves the change with no manual re-activation in dev. Commit only the `.os-meta.xml`, not the generated `lwc/sgv*English` bundle; upper sandboxes may still need a manual activation.
- **A parent OmniScript compiles its embedded child OmniScripts into its own `OmniProcessCompilation`.** Changing only a reusable child (for example `SgvReuseGrantRequestInfo`, embedded in `SgvFoundation`) leaves the parent serving the old child until the parent is re-activated. Deploying the parent in the same deploy does not help: in dev the parent compiled one second before the child and kept the old copy. Re-activate the parent in OmniStudio after the child is deployed, and confirm by checking the parent's compiled `Content` for the changed property. After a re-activation or deploy, test in a fresh private window: the browser keeps the old OmniScript definition in site storage, so an existing session can show the old form even with DevTools "Disable cache" on.
- **Foundation's Proposal Name field is `ProposalName` (no space)** in `SgvReuseGrantRequestInfo`; the other application types use `Proposal Name`. `SgvDrExtractGrantRequestInfo` prefills `Grant Request Information:ProposalName`. `SgvDrPostGrantRequestInfo` still reads `Grant Request Information:Proposal Name`, so the Foundation form never writes `ApplicationName`; `SgvDrPostBudgetAllocFoundation` copies `ProposalName` to the budget allocation Name. Check element names against DataRaptor JSON keys when a prefilled field shows blank.
- **A portal user without the `SGV_Partner` and `SGV_Omnistudio_Experience_Users_Group` permission set groups sees a blank OmniScript area** (the page header renders, the form does not, no clear console error). Most active `SGV_Customer Community Plus - Partner` users have both. Check these first when a site form does not load.
- **Dev test nonprofit for every application type:** portal user Paula Garza (`005D2000005kkbZIAQ`, contact `003D200000pL4erIAC`, account "VJ Org Search 1 Testing") has both permission set groups and open (Invited or In Progress) applications of every type. Site page per type comes from `SGV_ApplicationToOmniScript.SGV_Page_Name__c` (for example `/s/foundation-application?c__target=foundation-application&c__layout=lightning&ContextId=<Id>`).
- **Dev test nonprofit for Leadership Giving:** account FOREVER CAPTAIN POODAMAN THE AHMAD BUTLER FOUNDATION (`001D200001A2ZBPIA3`), portal user Darvids Kehlley (`005dh00000JGf2fAAD`, contact `003dh00000nWaagAAC`), owned by the user for testing. Log in as that user from the contact, or with `ui-shot` via `/servlet/servlet.su?oid=00DD20000001uci&retURL=%2F<contactId>&sunetworkid=0DBD20000004EMW&sunetworkuserid=<15-char user Id>` followed by a `goto` to the site URL.
- **`ui-shot` on an IndividualApplication record** opens in whatever app was last used (the OmniStudio app shows a different record page). `goto /lightning/app/c__SGV_Grant_Management` first. The Lightning label of the FundingAward layout section "Funding Award Awardee Information" shows as "Awardee Information" (`customLabel` false).

## Volunteer enrollments (Source: verified in dev-sgv-comm and the repo)
- **`SGV_Volunteer_Enrollment__c` lives in the comm org.** The employee org only sees it as the external object `SGV_Volunteer_Enrollment_c__x`. Employees submit hours from the employee site through an integration user, so user-level custom setting values for a tester do not apply to site submissions.
- **Records created by automation set `Processed_by_Automation__c`.** VE validation rules use it to recognize automation (`Only_Automation_Can_Process`, `Hours_not_be_processed_for_Invalid_Orgs`, and `Dates_in_current_year_or_prior_if_in_Jan` on insert). `SGV_T4TEligibilityHandler` inserts a "Split from" VE with the leftover hours when an approval to To Be Processed crosses `T4T_Hours_per_Ticket`. The `SGV_Auto_Submit_Volunteer_Hours` scheduled flow inserts "Split from" VEs for multi-day events. Both copy the original dates, so any insert-time date rule must exempt them.
- **`ORG_Control_VolunteerEnrollment__c.Prior_Year_Hours_Test_Date__c`** replaces `TODAY()` in `Dates_in_current_year_or_prior_if_in_Jan`. Set it on one tester's user-level record only, never at org or profile level, and delete the record when done. A user-level record also overrides every checkbox on the setting (rule bypasses and the VE trigger kill switches).
- **Test-only users in upper sandboxes have user-level `ORG_Control_VolunteerEnrollment__c` records with rules or triggers switched off** (deployer and migration users). Never test VE rules as those users.
- **`SGV_T4TAutoApprovalBatch`** (hourly, on when `SGV_SetupParameter.T4T_Auto_Approval.Active__c` is true) only acts on T4T IndividualApplications in Submitted and never updates VEs. A newly earned T4T application starts in Invited.

## To confirm with the user (not yet verified)
- Where SGV-specific docs live for the comm org (the repo's docs are BOD-focused).
- Whether SGV has its own test data factory (the known one is EIA-only).
- Experience Cloud "Login As" selectors for testing as a portal user. A working Login As URL pattern exists in `~/Projects/sf-vim-motions` (`loginAsUrl` in `content/palette-ui.js`): `/servlet/servlet.su?oid=<ORGID>&suorgadminid=<USERID>&targetURL=%2F&retURL=%2F`.
