---
name: bod
description: Board of Directors (BOD) Guest & Giving Travel Portal in the comm org (~/Projects/comm-org, BOD_* Apex and LWC). Use for allocations, carryover, issuance windows, expiration, retirement, balances, the BOD Case layer (BOD_CaseDomain, BOD_CaseSelector, BOD_CaseService), BOD tests, Gearset test selection, and known BOD defects.
---

# BOD (Board of Directors app) - comm org

Org aliases (dev/qa/uat/prod): `dev-sgv-comm` / `qa-commdata` / `uat-commdata` / `prod-communities` (registry: `kiro-project show bod`).
Repo: `~/Projects/comm-org`. Code prefixes: `BOD_` (166 Apex classes, 27 LWC `bod*`, 14 objects). PMD ruleset: `pmd_gearset_standard_ruleset.xml` at the repo root.
Data: dev is fine for tests you create. QA and UAT are acceptable for reads. Prod is read-only, for investigation.
Changes to BOD happen in dev only unless the user directs otherwise. Gearset does every commit/deploy beyond dev.

Maintenance: free to edit (see `sf-base.md`, "Knowledge"). Sections marked Source say where a fact came from. The facts below were carried over from the previous `bod-dev` prompt and the BOD docs; they were not re-verified against the org when moved here.

## Read on demand (not preloaded)
`~/Projects/comm-org/requirements.md`, `design.md`, `BOD_README.md`, `BOD_APPLICATION_OVERVIEW.md`, `BOD_BATCH_JOBS_README.md`,
`unpackaged/main/default/ADMIN_BOD_Site_Setup.md`, `ADMIN_BOD_Sharing_Setup.md`.

## Facts confirmed from code (Source: previous bod-dev prompt and BOD docs)
- **Allocation creation happens in only two places:** `BOD_AllocationRefreshBatch` (annual, Jan 1; new-year buckets with a Jan 1 + two-year issuance window) and `BOD_Release1Migration` (one-time load). No Contact trigger, record-page button, daily job, or flow provisions allocations for a newly created Board member: a mid-year director gets nothing until the next annual refresh (known business and tech gap).
- **Scheduled jobs:** three daily (`BOD_RetirementLifecycleBatch`, `BOD_ExpirationBatch`, `BOD_StatusSyncQueueable`) and one annual (`BOD_AllocationRefreshBatch`). Only the annual one creates allocations. The daily expiration job only marks buckets `Expired` and posts a negative Expiration ledger row.
- **Balance queries must filter `Status__c = 'Active'`.** `Superseded` and `Expired` rows are audit history and must not be summed. Use `Available_Quantity__c` (or the snapshot / `BOD_BalanceService.getRetiredBreakdown`) for remaining, not `Original_Quantity__c`.
- **Retired detection:** `Contact.BOD_Board_Status__c = 'Retired'` (values Active / Retired / Ineligible). Derived and flipped by `BOD_ContactTriggerHandler` and `BOD_RetirementLifecycleBatch` off retirement dates.

## Case layer and Individual Applications (Source: previous bod-dev prompt)
- `IndividualApplication.ApplicationCaseId` is used for all Charitable cases. It is sparsely populated: CEO-2321 stamps it only when the Case-side link (`Case.IndividualApplication__c`) is set or changed, so older linked records were never backfilled (in dev, 4 of 6 linked Charitable Cases have it null). New automation should still key on `ApplicationCaseId` but will silently no-op for pre-implementation records until a backfill runs.
- **Charitable Case status graph:** there is no `Submitted -> Awaiting Nonprofit Application` edge. Only `In Progress -> Awaiting Nonprofit Application` is legal (`BOD_CaseDomain.buildTransitionGraph`). `Submitted -> In Progress` is also gated by `enforceAssignmentBeforeProgress`, which blocks the move while the Case is queue-owned (OwnerId prefix `00G`).
- **The Case trigger stamps queue ownership on insert:** every new BOD Case defaults to its per-type "Unassigned" queue. Test helpers that insert a Case and advance it to In Progress must set `BOD_CaseDomain.skipAssignmentBeforeProgressCheck = true`.
- `Case.Status` has field history tracking, so status auditability is already satisfied.
- Reaching "Awaiting Nonprofit Application" has no side effects (no ledger row, no notification), so a status-only write to it is surgical.
- **FLS caution in `BOD_CaseSelector`:** `getByIds` queries about 11 `BOD_*` fields `WITH USER_MODE`, and one missing FLS grant fails the whole read. Automation that only needs lifecycle state should use the lean `getStatusByIds` (Id, Status, RecordTypeId).

## Gearset test selection for the Case layer (Source: previous bod-dev prompt)
`BOD_CaseSelector` and `BOD_CaseService` cannot clear 75% from their own diff-matched tests. This selection is verified (52 tests, all passing; it also excludes the known-broken property tests):
`BOD_CaseServiceTest`, `SGV_IndividualApplicationHandlerTest`, `BOD_BudgetAllocationTriggerHandlerTest`, `BOD_MemberInsightControllerTest`, `BOD_ChangedSelectorCoverageTest`, `BOD_OverageFulfillmentTest`.
Result: `BOD_CaseSelector` 98%, `BOD_CaseService` 89%, `SGV_IndividualApplicationHandler` 94%, `BOD_BudgetAllocationSelector` 100%.
`BOD_MemberInsightControllerTest` is the largest single contributor to `BOD_CaseSelector` (58% alone) despite its name.

## Known defects (Source: previous bod-dev prompt)
Two property tests fail deterministically (same replay seeds each run; real defects, not flakiness). They block any full-suite or `RunLocalTests` validation:
- `BOD_AllocationPriorityTest.property2_drawdownConsumesBucketsInPriorityOrder`: `List index out of bounds: -1` (seed 88002). May indicate a real balance bug, not a bad fixture.
- `BOD_EntitlementAttributionTest.property19_entitlementAppliesToRequestedForRegardlessOfSubmittedBy`: `Request pass quantity exceeds available balance` (seed 88001).

## Trigger framework
Org-wide triggers route through `ORG_TriggerContext.handle(...)`, with a per-object `ORG_Control_<Object>__c` custom setting holding `Trigger_Disable_*`, `Validation_Disable_*`, `Flow_Disable_*` kill switches. New automation follows this pattern and adds a named kill switch.
