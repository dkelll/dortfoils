---
name: sgv-emp
description: Southwest Gives (SGV) in the employee org (~/Projects/emp-org, SGV_* Apex and sgv* LWC, the Southwest Gives Experience site). Use for employee-facing SGV work - Submit My Organization, Nominate, Log Hours, Create Team Event, nonprofit search, employee giving.
---

# SGV (Southwest Gives) - employee org

Employee actions happen in the employee org. Business and customer actions are in the comm org: see `sgv-comm`.
Org aliases (dev/qa/uat/prod): `dev-sgv-emp` / `qa-empinsight` / `uat-fc3swa` / `prod-employee` (`kiro-project show sgv-emp`). QA and UAT are shared with Moments.
Repo: `~/Projects/emp-org` (shared with Moments). Code prefixes: `SGV_` (49 Apex classes, 28 objects), `sgv*` LWC (39).
Data quality: prod is the source of truth (read-only). UAT has good data. Dev and QA are usually junk.

Maintenance: free to edit (see `sf-base.md`, "Knowledge").

## The Southwest Gives Experience site (Source: verified against dev-sgv-emp and the repo)
- Network "Southwest Gives", URL path prefix `southwestgives`, live. Dev Network Id `0DB4w000000kAPrGAM`.
- Dev site: `https://southwest-es--csreeodev.sandbox.my.site.com/southwestgives/s/`. Bundle: `unpackaged/main/default/experiences/Southwest_Gives1/`.
- Routes seen: `log-hours` and `create-team-event`. LWC `c:sgv_SubmitMyOrganization` is used in both views (`views/logHours.json`, `views/createTeamEvent.json`).
- **Logging in for screenshots:** an org admin session (`sf org open --url-only`) does NOT carry into the site: it redirects to the site's own `/s/login/` page, and `/servlet/networks/switch?networkId=...` lands on the Lightning App Launcher instead. The page's "Are you an employee? Login here" link is the employee (likely SSO) login, which cannot be automated headlessly. Capturing the site needs a test user with a password in an environment variable (`ui-shot --login password`) or another route the user provides.
- Other employee-org sites share this org: Employee Insights (`moments`), Employee Care (`EC`), ESC, Alumni Network, Coheart Care Bot terms.

## Employee Contact sync to the comm org (Source: verified in prod-employee and prod-communities)
- Flows `SGV_Create_External_contacts` (Contact create) and `SGV_Update_External_Contacts` (Contact update, on changes to FirstName, LastName, Email, Base_Employee_ID__c, Department, SWACM_Personnel_Area__c, Title, Base_Hire_Date__c, Base_Termination_Date_del__c, SWACM_Customer_Specific_Employee_Status__c, SWACM_MGMT_Level__c) write `SGV_Contact__x` through the cross-org data source `Community_Org`. Both only sync record type Employee with `Base_Employee_ID__c` starting with lowercase "e". The Update flow also creates the external Contact when none exists. Match key: emp `Base_Employee_ID__c` = comm Contact `SGV_Employee_Number__c`.
- Both run on an async-after-commit path as the user who saved the Contact. Since `Community_Org` moved to the named credential `SGV_CommunityOrg` (2026-12-03), that user needs principal access to `SGV_Community_Org_External_Credential` (granted by `SGV_Create_and_Edit_Volunteer_Enrollments`, a component of the `SGV_SWA_Applicant_and_Volunteer` and `SGV_Leader_or_SWA_Board_Members` groups). Contacts are fed by the "IDF SystemUser" integration user (`0052E00000JgWy6QAF`).
- `Query_External_Contact` (the first Get Records in both flows) has no fault connector: a credential or callout failure there sends the unhandled flow error email and writes nothing to `SGV_Log_Entry__c`. Create and Update failures do log (Subject `SGV Create External Contacts`, Type ERROR).
- Apex SOQL on `SGV_Contact__x` with a large `IN` list fails with "Unsupported Media Type ... text/html" because the adapter sends it as one GET URL. Chunks of 100 values work. These lookups did not count toward `Limits.getCallouts()`; 90 `Database.insertImmediate` writes took about 42 seconds.
- On the comm side, the Integration User (`005Hu00000QoS7eIAF`, not the noreply one) creates the Contacts, with record type `SGV_Employee` and an Account assigned from personnel area by comm-org automation.

## To confirm with the user (not yet verified)
- The test user and credential variable names for the Southwest Gives site (the password rotates; on a rejected login the tools blank the variable and stop).
- Whether SGV-employee has a test data factory (the known one is EIA-only).
- SGV-specific docs for the employee org (the repo README is the GitLab template).
