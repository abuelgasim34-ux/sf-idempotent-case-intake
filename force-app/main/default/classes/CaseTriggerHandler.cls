public with sharing class CaseTriggerHandler {
    @TestVisible
    private static Set<Id> processedCaseIds = new Set<Id>();

    public static void beforeInsert(List<Case> newCases) {
        for (Case c : newCases) {
            if (String.isNotBlank(c.Idempotency_Key__c)) {
                c.Idempotency_Key__c = c.Idempotency_Key__c.trim().toLowerCase();
                if (String.isBlank(c.Origin)) {
                    c.Origin = 'Web';
                }
            }
        }
    }

    public static void afterInsert(List<Case> newCases) {
        List<Id> intakeIds = new List<Id>();
        for (Case c : newCases) {
            if (processedCaseIds.contains(c.Id)) {
                continue;
            }
            if (String.isNotBlank(c.Idempotency_Key__c)) {
                processedCaseIds.add(c.Id);
                intakeIds.add(c.Id);
            }
        }
    }
}
