import uk.blackt.broadcast.BroadcastClient;
public class ConformanceTest {
    public static void main(String[] args) throws Exception {
        String u = System.getenv("MOCK_API_URL");
        if (u == null || u.isEmpty()) u = "http://127.0.0.1:18089";
        BroadcastClient c = new BroadcastClient("bc_live_test_key", u);
        BroadcastClient cB = new BroadcastClient("bc_live_test_key_tenant_b", u);
        if (!c.health().contains("ok")) throw new AssertionError("health");
        if (!c.getTypes().contains("copymessage")) throw new AssertionError("types");
        if (!c.getLanguages().contains("en")) throw new AssertionError("languages");
        if (!c.listBots().contains("tenant_demo")) throw new AssertionError("bots tenant A");
        if (!cB.listBots().contains("tenant_beta")) throw new AssertionError("bots tenant B");
        if (!c.getStatus("123456789").contains("false")) throw new AssertionError("status");
        if (!c.sendBroadcast("{\"token\":\"123456789:EXAMPLE\",\"type\":\"copymessage\",\"process\":\"run\"}").contains("cmp_new")) throw new AssertionError("send");
        if (!c.stop("123456789").toLowerCase().contains("stop")) throw new AssertionError("stop");
        if (!c.listCampaigns().contains("cmp_1")) throw new AssertionError("campaigns");
        if (!c.getCampaign("cmp_1").contains("cmp_1")) throw new AssertionError("campaign get");
        if (!c.configureCleanup(true, "https://example.com/cb", "1234567890abcdef").contains("true")) throw new AssertionError("cleanup");
        if (c.toString().contains("bc_live_test_key")) throw new AssertionError("redaction");
        try { new BroadcastClient("bc_live_test_key", "http://remote.example"); throw new AssertionError("expected https check"); }
        catch (IllegalArgumentException ignored) {}
        try { c.request("GET", "/redirect-test", null, true); throw new AssertionError("expected redirect blocked"); }
        catch (BroadcastClient.ApiException e) { if (e.statusCode != 302) throw e; }
        try { new BroadcastClient("bc_live_bad", u).listBots(); throw new AssertionError("expected 401"); }
        catch (BroadcastClient.ApiException e) { if (e.statusCode != 401) throw e; }
        try { c.getStatus("999999"); throw new AssertionError("expected 404"); }
        catch (BroadcastClient.ApiException e) { if (e.statusCode != 404) throw e; }
        if (!BroadcastClient.verifyWebhookSecret("sec", "sec") || BroadcastClient.verifyWebhookSecret("a", "b")) throw new AssertionError("wh");
        System.out.println("JAVA_SDK_CONFORMANCE_PASS");
    }
}
