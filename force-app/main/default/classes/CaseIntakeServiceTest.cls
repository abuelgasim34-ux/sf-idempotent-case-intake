@IsTest
private class CaseIntakeServiceTest {
    @IsTest
    static void testIdempotentCreateReplayAndAsyncLogs() {
        CaseIntakeService.IntakeRequest firstReq = TestFactory.buildRequest(
            '  EXT-CASE-1001  ',
            'API Webhook Timeout on Checkout',
            'High'
        );
        firstReq.origin = null;

        CaseIntakeService.IntakeRequest replayReq = TestFactory.buildRequest(
            'ext-case-1001',
            'API Webhook Timeout on Checkout (Updated)',
            'High'
        );

        Test.startTest();
        List<CaseIntakeService.IntakeResult> firstResults = CaseIntakeService.processRequests(
            new List<CaseIntakeService.IntakeRequest>{ firstReq }
        );
        List<CaseIntakeService.IntakeResult> replayResults = CaseIntakeService.processRequests(
            new List<CaseIntakeService.IntakeRequest>{ replayReq }
        );
        Test.stopTest();

        System.assertEquals(201, firstResults[0].statusCode);
        System.assertEquals(200, replayResults[0].statusCode);
        System.assertEquals(firstResults[0].caseId, replayResults[0].caseId);

        List<Case> cases = [
            SELECT Id, Subject, Origin, Idempotency_Key__c
            FROM Case
            WHERE Idempotency_Key__c = 'ext-case-1001'
        ];
        System.assertEquals(1, cases.size());
        System.assertEquals('API Webhook Timeout on Checkout (Updated)', cases[0].Subject);
        System.assertEquals('Web', cases[0].Origin);

        List<Integration_Log__c> logs = [
            SELECT Id, Status__c, Idempotency_Key__c
            FROM Integration_Log__c
            WHERE Idempotency_Key__c = 'ext-case-1001'
        ];
        System.assertEquals(2, logs.size());
    }

    @IsTest
    static void testBulkLoad200Records() {
        List<CaseIntakeService.IntakeRequest> bulkBatch = TestFactory.buildBulkRequests(200);

        Test.startTest();
        List<CaseIntakeService.IntakeResult> results = CaseIntakeService.processRequests(bulkBatch);
        Test.stopTest();

        System.assertEquals(200, results.size());
        for (CaseIntakeService.IntakeResult res : results) {
            System.assertEquals(201, res.statusCode);
        }

        Integer createdCount = [
            SELECT COUNT()
            FROM Case
            WHERE Idempotency_Key__c LIKE 'bulk-key-%'
        ];
        System.assertEquals(200, createdCount);
    }

    @IsTest
    static void testQuarantineAndRetryableClassification() {
        CaseIntakeService.IntakeRequest validReq = TestFactory.buildRequest('MIXED-VALID-01', 'Valid Ticket', 'Medium');
        CaseIntakeService.IntakeRequest missingKeyReq = TestFactory.buildRequest('   ', 'Missing Key Ticket', 'Low');
        CaseIntakeService.IntakeRequest missingSubjectReq = TestFactory.buildRequest('MIXED-BAD-02', '', 'Low');

        Test.startTest();
        List<CaseIntakeService.IntakeResult> results = CaseIntakeService.processRequests(
            new List<CaseIntakeService.IntakeRequest>{ validReq, missingKeyReq, missingSubjectReq }
        );
        Test.stopTest();

        System.assertEquals(201, results[0].statusCode);
        System.assertEquals(400, results[1].statusCode);
        System.assertEquals(400, results[2].statusCode);
        System.assertEquals(true, CaseIntakeService.isTransientStatusCode('UNABLE_TO_LOCK_ROW'));
        System.assertEquals(true, CaseIntakeService.isTransientStatusCode('REQUEST_LIMIT_EXCEEDED'));
        System.assertEquals(false, CaseIntakeService.isTransientStatusCode('FIELD_CUSTOM_VALIDATION_EXCEPTION'));
    }

    @IsTest
    static void testRestResourcePostAndErrorResponses() {
        CaseIntakeService.IntakeRequest payload = TestFactory.buildRequest('REST-CASE-777', 'Inbound REST API Case', 'High');

        Test.startTest();
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/v1/case-intake/';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf(JSON.serialize(payload));
        RestContext.request = req;
        RestContext.response = res;
        CaseIntakeResource.handlePost();
        System.assertEquals(201, res.statusCode);

        RestRequest emptyReq = new RestRequest();
        RestResponse emptyRes = new RestResponse();
        emptyReq.requestURI = '/services/apexrest/v1/case-intake/';
        emptyReq.httpMethod = 'POST';
        emptyReq.requestBody = Blob.valueOf('');
        RestContext.request = emptyReq;
        RestContext.response = emptyRes;
        CaseIntakeResource.handlePost();
        System.assertEquals(400, emptyRes.statusCode);

        RestRequest badJsonReq = new RestRequest();
        RestResponse badJsonRes = new RestResponse();
        badJsonReq.requestURI = '/services/apexrest/v1/case-intake/';
        badJsonReq.httpMethod = 'POST';
        badJsonReq.requestBody = Blob.valueOf('{invalid-json');
        RestContext.request = badJsonReq;
        RestContext.response = badJsonRes;
        CaseIntakeResource.handlePost();
        System.assertEquals(400, badJsonRes.statusCode);
        Test.stopTest();
    }

    @IsTest
    static void testSecurityRunAsRestrictedUser() {
        User restrictedUser = TestFactory.createRestrictedUser();
        CaseIntakeService.IntakeRequest req = TestFactory.buildRequest('SEC-TEST-01', 'Restricted User Attempt', 'Low');

        Test.startTest();
        List<CaseIntakeService.IntakeResult> results;
        System.runAs(restrictedUser) {
            results = CaseIntakeService.processRequests(
                new List<CaseIntakeService.IntakeRequest>{ req }
            );
        }
        Test.stopTest();

        System.assertEquals(403, results[0].statusCode);
        System.assertEquals('Quarantined', results[0].outcome);
    }
}
