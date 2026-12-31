# Salesforce-Native Idempotent Case Intake & Sync Layer

A 100% native Salesforce REST API ingestion, atomic deduplication, and asynchronous telemetry framework built with **Apex**, **SOQL/DML**, **Queueable Apex**, and **SFDX**—requiring zero external middleware.

---

## Architecture Overview

```text
Client / Webhook (POST /services/apexrest/v1/case-intake/)
  │
  ▼
CaseIntakeResource (@RestResource — thin HTTP wrapper, HTTP status mapping)
  │
  ▼
CaseIntakeService (with sharing — key normalization, CRUD & Security.stripInaccessible FLS check)
  │
  ▼
Database.upsert(cases, Case.Idempotency_Key__c, false)  ──► Atomic External ID Lock (Race-Condition Safe)
  │
  ▼
CaseTrigger ──► CaseTriggerHandler (bulkified before/after insert, recursion guard, zero SOQL/DML in loops)
  │
  ▼
CaseLogQueueable (async Queueable telemetry ──► Integration_Log__c: Success | Duplicate_Ignored | Quarantined | Retryable_Error)
```

---

## Key Engineering Decisions & Trade-Offs

### 1. Atomic External ID Upsert vs. Pre-Route SOQL Lookup (Race-Condition Safety)
- **Why External ID Upsert Wins:** A traditional `SELECT` followed by `INSERT`/`UPDATE` is vulnerable to read-before-write race conditions when concurrent webhooks arrive within the same millisecond—both queries can return `0` matches and create duplicate records.
- **Database-Level Guarantee:** Marking `Case.Idempotency_Key__c` as **Unique + External ID** (combined with consistent `trim().toLowerCase()` normalization) delegates deduplication to Salesforce's database row-lock layer via `Database.upsert(..., Case.Idempotency_Key__c, false)`, making concurrent replays strictly idempotent.

### 2. Defense-in-Depth Security (`with sharing` + CRUD/FLS)
- `CaseIntakeService` runs in `with sharing` context, explicitly verifies `Schema.sObjectType.Case.isCreateable()` / `isUpdateable()`, and filters every candidate record through `Security.stripInaccessible(AccessType.UPSERTABLE, ...)`.
- If a caller lacks field-level access to any mapped `Case` field, the service halts cleanly with `HTTP 403` and logs a `Quarantined` audit record rather than silently dropping fields.

### 3. Asynchronous Telemetry & Failure Classification (`CaseLogQueueable`)
- Telemetry writes to `Integration_Log__c` are offloaded to a `Queueable` job (`CaseLogQueueable`) so audit logging never adds synchronous DML latency to inbound API responses.
- Failures are classified into **hard validation/security errors (`Quarantined`)** for manual triage vs. **transient lock/limit failures (`Retryable_Error` for `UNABLE_TO_LOCK_ROW` / `REQUEST_LIMIT_EXCEEDED`)** eligible for automated replay.

---

## Verification & Code Coverage

| Component | Type | Coverage |
| :--- | :--- | :---: |
| `CaseIntakeResource` | Apex REST Endpoint | **100%** |
| `CaseTrigger` | Apex Trigger | **100%** |
| `CaseTriggerHandler` | Bulkified Trigger Handler | **100%** |
| `CaseLogQueueable` | Async Queueable Logger | **88%** |
| `CaseIntakeService` | Core Service & Security Layer | **78%** |
| **Org-Wide Coverage** | **5/5 Test Suites Passing** | **85%** |

### Test Matrix (`CaseIntakeServiceTest`)
- `testIdempotentCreateReplayAndAsyncLogs`: Verifies `201 Created` on initial request, `200 Duplicate_Replayed` on normalized replay (`'  EXT-CASE-1001  '` -> `'ext-case-1001'`), single-record DB integrity, and async `Integration_Log__c` persistence.
- `testBulkLoad200Records`: Processes 200 distinct payloads in a single execution context with zero governor limit errors.
- `testQuarantineAndRetryableClassification`: Verifies mixed-batch partial success (`allOrNone = false`), `Quarantined` telemetry for malformed inputs, and transient error detection.
- `testRestResourcePostAndErrorResponses`: Tests `@HttpPost` JSON deserialization, empty body (`400`), and malformed JSON (`400`).
- `testSecurityRunAsRestrictedUser`: Verifies `System.runAs` enforcement (`403 Quarantined`) for restricted profiles lacking `Case` CRUD/FLS.

---

## Live Verification Screenshots

### 1. Deduplicated Cases (`Idempotency_Key__c` Enforced)
![Deduplicated Cases](screenshots/01-salesforce-deduplicated-cases.png)

### 2. Asynchronous `Integration_Log__c` Telemetry (`Success`, `Duplicate_Ignored`, `Quarantined`)
![Integration Logs Telemetry](screenshots/02-salesforce-integration-logs-telemetry.png)

### 3. SFDX Apex Test Suite & Code Coverage (`5/5 Passed`)
![Apex Test Suite Coverage](screenshots/03-apex-test-suite-code-coverage.png)

### 4. Salesforce Setup Test Execution Verification
![Salesforce Setup Test Execution](screenshots/04-salesforce-setup-test-execution.png)

---

## Sample Live cURL Requests

### Create New Case (`201 Created`)
```bash
curl -X POST "\$INSTANCE_URL/services/apexrest/v1/case-intake/" \
  -H "Authorization: Bearer \$ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "idempotencyKey": "TICKET-9001",
    "subject": "Payment Webhook Timeout on Checkout",
    "description": "Initial inbound ticket via REST API.",
    "origin": "Web",
    "priority": "High",
    "suppliedEmail": "alex.rivera@acmeops.io",
    "suppliedName": "Alex Rivera"
  }'
```

### Idempotent Replay (`200 Duplicate_Replayed`)
```bash
curl -X POST "\$INSTANCE_URL/services/apexrest/v1/case-intake/" \
  -H "Authorization: Bearer \$ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "idempotencyKey": "  ticket-9001  ",
    "subject": "Payment Webhook Timeout on Checkout (Updated)",
    "priority": "High"
  }'
```
