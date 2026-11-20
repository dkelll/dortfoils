---
name: moments
description: Moments (EIA, Employee Insights) in the employee org (~/Projects/emp-org, EIA_* Apex and eia* LWC, the Moments Experience site at /moments). Use for the Active Moments / WCA dashboard, employee cards and sorting, event filters, AWS event-stream callouts, email comms, and the EIA dev test data factory.
---

# Moments (EIA) - employee org

Org aliases (dev/qa/uat/prod): `dev-moments` / `qa-empinsight` / `uat-fc3swa` / `prod-employee` (`kiro-project show moments`). QA and UAT are shared with SGV-employee.
Repo: `~/Projects/emp-org` (shared with SGV-employee). Code prefixes: `EIA_` (86 Apex classes, 25 objects), `eia*` LWC (38). The `eiaDashboard` LWC is the main dashboard.
Experience site: network "Employee Insights", URL path prefix `moments`. UAT site: `https://southwest-es--fc3swa.sandbox.my.site.com/moments/`.
Data quality: UAT has proper data. Prod is acceptable for troubleshooting and investigations (read-only). Dev and QA are sketchy.
Confluence: the "Moments Application EIA" page (id 161874008) and its subpages are the only EIA pages the agent may write to (`confluence-agent`).

Maintenance: free to edit (see `sf-base.md`, "Knowledge").

## Test data factory (EIA only)
There is an Apex class in the repo that generates Moments test data and also deletes and resets the data to a good state. **Use it first in dev** so tests are decoupled from external systems. The class name and how to invoke it are not recorded yet: ask the user, then write them here.
Test user: depends on the use case (for example Rachel Loudermilk). Ask the user which, then record the choice per use case.

## Facts (Source: Jira CEO-2150 resolution notes, verified read-only this session)
- WCA = the Active Moments dashboard for leaders. `getWCAReportees` returns the full reportee set (for example 347) but includes event data for only the first 30 (page 1). The remaining reportees have none, so a full-set cross-page sort needs a server-side change. Recommended fix is on the AWS side (sort and paginate server-side, or return lightweight sort keys), tracked with the AWS event-retrieval work (CEO-2008).
- Event data comes from AWS callouts. Their logs are in `EIA_Integration_Flow_Tracker__c`.
- Debug aid: the employee card has a per-user Debug Mode readout (`EIA_Debug_Mode__c` > Show Event Days) showing each event's days remaining.
- "Expiring soon" sort: most-expired-first by (`EventCreationDate` + `TimeToLive`); special events sort by `EventDate`.
- After AWS and SOQL hydration return each page in their own order, the client re-applies the active sort per page.

## To confirm with the user (not yet verified)
- Test data factory class name and invocation (above).
- An older note in the `gitlab-mcp` prompt names a GitLab project `sfeeorg/salesforce/swa-ee-org` with target branch `SWA-EIA-develop` and stages EIA-QA-validate, EIA-QA-deploy (manual), EIA-UAT-validate. The current emp-org remote is `sfeeorg/salesforce/employee-org` on `master`. Confirm which still applies before relying on the pipeline description.
