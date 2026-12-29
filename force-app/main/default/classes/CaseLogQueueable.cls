public with sharing class CaseLogQueueable implements Queueable {
    private List<Integration_Log__c> logsToInsert;

    public CaseLogQueueable(List<Integration_Log__c> logs) {
        this.logsToInsert = (logs == null) ? new List<Integration_Log__c>() : logs;
    }

    public void execute(QueueableContext context) {
        if (logsToInsert.isEmpty()) {
            return;
        }
        if (!Schema.sObjectType.Integration_Log__c.isCreateable()) {
            return;
        }
        insert logsToInsert;
    }

    public static void enqueueLogs(List<Integration_Log__c> logs) {
        if (logs == null || logs.isEmpty()) {
            return;
        }
        if (Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
            System.enqueueJob(new CaseLogQueueable(logs));
        }
    }
}
