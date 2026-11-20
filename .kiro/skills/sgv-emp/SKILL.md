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

## To confirm with the user (not yet verified)
- The test user and credential variable names for the Southwest Gives site (the password rotates; on a rejected login the tools blank the variable and stop).
- Whether SGV-employee has a test data factory (the known one is EIA-only).
- SGV-specific docs for the employee org (the repo README is the GitLab template).
