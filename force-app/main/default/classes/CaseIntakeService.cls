public with sharing class CaseIntakeService {
    private static final Integer MAX_LONG_TEXT = 32768;
    private static final Integer MAX_SHORT_TEXT = 255;

    public class IntakeRequest {
        public String idempotencyKey;
        public String subject;
        public String description;
        public String origin;
        public String priority;
        public String suppliedEmail;
        public String suppliedName;
    }

    public class IntakeResult {
        public String idempotencyKey;
        public Id caseId;
        public String outcome;
        public Integer statusCode;
        public String message;

        public IntakeResult(String key, Id cId, String out, Integer code, String msg) {
            this.idempotencyKey = key;
            this.caseId = cId;
            this.outcome = out;
            this.statusCode = code;
            this.message = msg;
        }
    }

    public static String normalizeKey(String rawKey) {
        return String.isBlank(rawKey) ? null : rawKey.trim().toLowerCase();
    }

    public static List<IntakeResult> processRequests(List<IntakeRequest> requests) {
        List<IntakeResult> results = new List<IntakeResult>();
        if (requests == null || requests.isEmpty()) {
            return results;
        }

        List<Integration_Log__c> pendingLogs = new List<Integration_Log__c>();

        if (!Schema.sObjectType.Case.isCreateable() || !Schema.sObjectType.Case.isUpdateable()) {
            for (IntakeRequest req : requests) {
                String normKey = (req == null) ? null : normalizeKey(req.idempotencyKey);
                String errMsg = 'Insufficient CRUD privileges on Case object.';
                results.add(new IntakeResult(normKey, null, 'Quarantined', 403, errMsg));
                pendingLogs.add(buildLog(normKey, 'Quarantined', req, errMsg, 'Blocked by object CRUD check.'));
            }
            CaseLogQueueable.enqueueLogs(pendingLogs);
            return results;
        }

        List<Case> candidateCases = new List<Case>();
        List<Integer> validRequestIndexes = new List<Integer>();
        List<String> validNormalizedKeys = new List<String>();
        Set<String> seenBatchKeys = new Set<String>();

        for (Integer i = 0; i < requests.size(); i++) {
            IntakeRequest req = requests[i];
            String normKey = (req == null) ? null : normalizeKey(req.idempotencyKey);

            if (req == null || String.isBlank(normKey) || String.isBlank(req.subject)) {
                String errMsg = 'Missing required fields: idempotencyKey and subject are mandatory.';
                results.add(new IntakeResult(normKey, null, 'Quarantined', 400, errMsg));
                pendingLogs.add(buildLog(normKey, 'Quarantined', req, errMsg, 'Failed pre-DML schema validation.'));
                continue;
            }

            if (seenBatchKeys.contains(normKey)) {
                String dupMsg = 'Duplicate idempotencyKey suppressed within the same request batch.';
                results.add(new IntakeResult(normKey, null, 'Duplicate_Replayed', 200, dupMsg));
                pendingLogs.add(buildLog(normKey, 'Duplicate_Ignored', req, null, dupMsg));
                continue;
            }
            seenBatchKeys.add(normKey);

            results.add(null);
            validRequestIndexes.add(i);
            validNormalizedKeys.add(normKey);

            Case c = new Case(
                Idempotency_Key__c = normKey,
                Subject = req.subject.trim(),
                Description = req.description,
                Origin = String.isBlank(req.origin) ? 'Web' : req.origin.trim(),
                Priority = String.isBlank(req.priority) ? 'Medium' : req.priority.trim(),
                SuppliedEmail = String.isBlank(req.suppliedEmail) ? null : req.suppliedEmail.trim().toLowerCase(),
                SuppliedName = String.isBlank(req.suppliedName) ? null : req.suppliedName.trim()
            );
            candidateCases.add(c);
        }

        if (!candidateCases.isEmpty()) {
            SObjectAccessDecision securityDecision = Security.stripInaccessible(
                AccessType.UPSERTABLE,
                candidateCases
            );

            Map<String, Set<String>> removedFieldsByObj = securityDecision.getRemovedFields();
            if (removedFieldsByObj.containsKey('Case') && !removedFieldsByObj.get('Case').isEmpty()) {
                String deniedFields = String.join(new List<String>(removedFieldsByObj.get('Case')), ', ');
                String flsError = 'FLS enforcement blocked inaccessible Case fields: ' + deniedFields;
                for (Integer k = 0; k < validRequestIndexes.size(); k++) {
                    Integer targetIdx = validRequestIndexes[k];
                    String normKey = validNormalizedKeys[k];
                    results[targetIdx] = new IntakeResult(normKey, null, 'Quarantined', 403, flsError);
                    pendingLogs.add(buildLog(normKey, 'Quarantined', requests[targetIdx], flsError, 'Blocked by Security.stripInaccessible.'));
                }
                CaseLogQueueable.enqueueLogs(pendingLogs);
                return results;
            }

            List<Case> sanitizedCases = (List<Case>) securityDecision.getRecords();
            List<Database.UpsertResult> upsertResults = Database.upsert(
                sanitizedCases,
                Case.Idempotency_Key__c,
                false
            );

            for (Integer j = 0; j < upsertResults.size(); j++) {
                Database.UpsertResult ur = upsertResults[j];
                Integer targetIdx = validRequestIndexes[j];
                String normKey = validNormalizedKeys[j];
                IntakeRequest origReq = requests[targetIdx];

                if (ur.isSuccess()) {
                    Boolean created = ur.isCreated();
                    String action = created ? 'Created' : 'Duplicate_Replayed';
                    Integer code = created ? 201 : 200;
                    String msg = created ? 'Case created.' : 'Existing Case updated idempotently.';
                    String logStatus = created ? 'Success' : 'Duplicate_Ignored';

                    results[targetIdx] = new IntakeResult(normKey, ur.getId(), action, code, msg);
                    pendingLogs.add(buildLog(normKey, logStatus, origReq, null, msg));
                } else {
                    List<String> errMsgs = new List<String>();
                    Boolean isRetryable = false;
                    for (Database.Error err : ur.getErrors()) {
                        String codeStr = String.valueOf(err.getStatusCode());
                        errMsgs.add(codeStr + ': ' + err.getMessage());
                        if (isTransientStatusCode(codeStr)) {
                            isRetryable = true;
                        }
                    }
                    String joinedErr = String.join(errMsgs, '; ');
                    String failureStatus = isRetryable ? 'Retryable_Error' : 'Quarantined';
                    Integer httpCode = isRetryable ? 503 : 422;

                    results[targetIdx] = new IntakeResult(normKey, null, failureStatus, httpCode, joinedErr);
                    pendingLogs.add(buildLog(
                        normKey,
                        failureStatus,
                        origReq,
                        joinedErr,
                        isRetryable ? 'Transient lock/limit error eligible for automated replay.' : 'Hard validation failure routed to manual quarantine.'
                    ));
                }
            }
        }

        CaseLogQueueable.enqueueLogs(pendingLogs);
        return results;
    }

    @TestVisible
    private static Boolean isTransientStatusCode(String statusCodeStr) {
        if (String.isBlank(statusCodeStr)) {
            return false;
        }
        return statusCodeStr.contains('UNABLE_TO_LOCK_ROW') ||
               statusCodeStr.contains('REQUEST_LIMIT_EXCEEDED') ||
               statusCodeStr.contains('SERVER_UNAVAILABLE');
    }

    private static Integration_Log__c buildLog(
        String key,
        String status,
        IntakeRequest req,
        String errorMsg,
        String notes
    ) {
        String rawPayload = (req == null) ? null : JSON.serialize(req);
        return new Integration_Log__c(
            Idempotency_Key__c = String.isBlank(key) ? null : key.left(MAX_SHORT_TEXT),
            Status__c = status,
            Payload__c = String.isBlank(rawPayload) ? null : rawPayload.left(MAX_LONG_TEXT),
            Error_Message__c = String.isBlank(errorMsg) ? null : errorMsg.left(MAX_LONG_TEXT),
            Replay_Notes__c = String.isBlank(notes) ? null : notes.left(MAX_SHORT_TEXT)
        );
    }
}
