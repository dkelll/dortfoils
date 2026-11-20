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

## To confirm with the user (not yet verified)
- Where SGV-specific docs live for the comm org (the repo's docs are BOD-focused).
- Whether SGV has its own test data factory (the known one is EIA-only).
- Experience Cloud "Login As" selectors for testing as a portal user. A working Login As URL pattern exists in `~/Projects/sf-vim-motions` (`loginAsUrl` in `content/palette-ui.js`): `/servlet/servlet.su?oid=<ORGID>&suorgadminid=<USERID>&targetURL=%2F&retURL=%2F`.
