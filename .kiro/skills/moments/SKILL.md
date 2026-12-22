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
**Use it first in dev** so tests are decoupled from external systems.
- `EIA_DataFactory` (with `EIA_DataFactoryTest`). Run it from Anonymous Apex in `dev-moments`: `EIA_DataFactory.setup();`, `.wipe();`, `.reset();`, or `.setupUser();`. It upserts about 20 "Dunder Mifflin" Contacts keyed `Base_ContactExternalId__c LIKE 'MOCK_%'` (`wipe()` deletes them). It also creates or updates the leader User David Wallace (`EmployeeNumber` e900001, `EIA_AD_Attribute__c = 'MOMENTS_IF_CORP_DIR_D'`) and assigns `EIA_Care_Permissions`. Users are never deleted.
- AWS mock callouts: `EIA_MockCalloutService`, switched on by the `EIA_Mock_Service__c.Enable__c` custom setting, serve `EIA_Mock_*` static resources.
- These classes are not on `master`. They live on the remote branches `feature/CEO-1441-data-factory` (factory, mock service, `EIA_AWSCalloutPagination`, `EIA_WorkerIdValidator`) and `feature/CEO-1319-1473-mock-callouts` (more `EIA_Mock_*` JSON). They are deployed in `dev-moments`. Do not commit them with an unrelated story.
Test user: depends on the use case (for example Rachel Loudermilk). Ask the user which, then record the choice per use case.

## Facts (Source: Jira CEO-2150 resolution notes, verified read-only this session)
- WCA = the Active Moments dashboard for leaders. `getWCAReportees` returns the full reportee set (for example 347) but includes event data for only the first 30 (page 1). The remaining reportees have none, so a full-set cross-page sort needs a server-side change. Recommended fix is on the AWS side (sort and paginate server-side, or return lightweight sort keys), tracked with the AWS event-retrieval work (CEO-2008).
- Event data comes from AWS callouts. Their logs are in `EIA_Integration_Flow_Tracker__c`.
- Debug aid: the employee card has a per-user Debug Mode readout (`EIA_Debug_Mode__c` > Show Event Days) showing each event's days remaining.
- "Expiring soon" sort: most-expired-first by (`EventCreationDate` + `TimeToLive`); special events sort by `EventDate`.
- After AWS and SOQL hydration return each page in their own order, the client re-applies the active sort per page.
- AD groups: Moments AD groups are stored on `User.EIA_AD_Attribute__c` (Text 250, one value in prod, for example `MOMENTS_SMC_LEADERS_D`, `MOMENTS_IF_CORP_DIR_D`, `MOMENTS_CORP_DIR_D`). From a Contact, read it as `UserId__r.EIA_AD_Attribute__c`. The SMC group is `MOMENTS_SMC_LEADERS_D`, the same value as `Label.EIA_Moments_SMC_Leader`. Prod membership does not match the official SMC roster: as of Dec 2026, 35 of the 56 people in the Oct 2026 SMC PDF had the group.
- Moments Communications audiences are configured in `EIA_Moments_Comms_Workgroup__mdt` and resolved to a Contact WHERE clause in `EIA_MomentsCommunicationsController.buildAudienceWhereClause`. A workgroup with no `Departments__c` shows as a single row with no departments under it in `eiaMomentsComms`.
- SMC workgroup: matches `Contact.SWACM_MGMT_Level__c` in CEO, COO, Executive Vice President, Senior Vice President, Vice President (via `Mgmt_Level_Values__c`), shown as one child row labelled by `Mgmt_Level_Group_Label__c` ("VP to CEO"). It does not use AD groups or any department.
- QMO send testing: UAT (`uat-fc3swa`) has a UAT-only workgroup record `EIA_Moments_Comms_Workgroup.QMO_Testing` (label "QMO Testing", department "QA Test Department") containing a single QMO test user. QMO tests real sends against it instead of a real audience. It is not in source control and not in QA, so deploys do not touch it. Never send a real email to a production-sized grouping in UAT.

## To confirm with the user (not yet verified)
- An older note in the `gitlab-mcp` prompt names a GitLab project `sfeeorg/salesforce/swa-ee-org` with target branch `SWA-EIA-develop` and stages EIA-QA-validate, EIA-QA-deploy (manual), EIA-UAT-validate. The current emp-org remote is `sfeeorg/salesforce/employee-org` on `master`. Confirm which still applies before relying on the pipeline description.
