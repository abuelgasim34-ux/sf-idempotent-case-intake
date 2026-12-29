@IsTest
public class TestFactory {
    public static CaseIntakeService.IntakeRequest buildRequest(
        String key,
        String subject,
        String priority
    ) {
        CaseIntakeService.IntakeRequest req = new CaseIntakeService.IntakeRequest();
        req.idempotencyKey = key;
        req.subject = subject;
        req.description = 'Automated test payload for ' + key;
        req.origin = 'Web';
        req.priority = priority;
        req.suppliedEmail = 'requester@example.com';
        req.suppliedName = 'Test Requester';
        return req;
    }

    public static List<CaseIntakeService.IntakeRequest> buildBulkRequests(Integer count) {
        List<CaseIntakeService.IntakeRequest> batch = new List<CaseIntakeService.IntakeRequest>();
        for (Integer i = 0; i < count; i++) {
            batch.add(buildRequest(
                'BULK-KEY-' + i,
                'Bulk Case Subject #' + i,
                'Medium'
            ));
        }
        return batch;
    }

    public static User createRestrictedUser() {
        List<Profile> profiles = [
            SELECT Id
            FROM Profile
            WHERE Name IN ('Minimum Access - Salesforce', 'Standard User', 'Read Only')
            ORDER BY Name ASC
            LIMIT 1
        ];
        String uniqueSuffix = String.valueOf(Crypto.getRandomInteger()).replace('-', '') +
            String.valueOf(Datetime.now().getTime());

        User u = new User(
            FirstName = 'Restricted',
            LastName = 'IntegrationUser',
            Alias = 'ruser',
            Email = 'restricted.' + uniqueSuffix + '@example.com',
            Username = 'restricted.' + uniqueSuffix + '@example.com.test',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/Phoenix',
            ProfileId = profiles[0].Id
        );
        insert u;
        return u;
    }
}
