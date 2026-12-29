@RestResource(urlMapping='/v1/case-intake/*')
global with sharing class CaseIntakeResource {
    @HttpPost
    global static void handlePost() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;
        res.addHeader('Content-Type', 'application/json');

        String body = (req.requestBody == null) ? '' : req.requestBody.toString();
        if (String.isBlank(body)) {
            res.statusCode = 400;
            res.responseBody = Blob.valueOf('{"error":"Request body cannot be empty."}');
            return;
        }

        try {
            CaseIntakeService.IntakeRequest payload = (CaseIntakeService.IntakeRequest) JSON.deserialize(
                body,
                CaseIntakeService.IntakeRequest.class
            );
            List<CaseIntakeService.IntakeResult> outcomes = CaseIntakeService.processRequests(
                new List<CaseIntakeService.IntakeRequest>{ payload }
            );
            CaseIntakeService.IntakeResult outcome = outcomes[0];
            res.statusCode = outcome.statusCode;
            res.responseBody = Blob.valueOf(JSON.serialize(outcome));
        } catch (JSONException je) {
            res.statusCode = 400;
            res.responseBody = Blob.valueOf(
                JSON.serialize(new Map<String, String>{ 'error' => 'Malformed JSON payload: ' + je.getMessage() })
            );
        } catch (Exception ex) {
            res.statusCode = 500;
            res.responseBody = Blob.valueOf(
                JSON.serialize(new Map<String, String>{ 'error' => ex.getMessage() })
            );
        }
    }
}
