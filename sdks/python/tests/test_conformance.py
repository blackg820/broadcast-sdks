import os, sys, unittest
from broadcast_sdk import (
    BroadcastClient, Configuration, WebhookVerifier,
    BroadcastError, AuthenticationError, AuthorizationError,
    ValidationError, RateLimitError, ServerError,
)

BASE = os.environ.get("MOCK_BASE_URL", "http://127.0.0.1:18089")

class TestPythonSDKConformance(unittest.TestCase):
    def setUp(self):
        self.client_a = BroadcastClient(config=Configuration(api_key="bc_live_test_key", base_url=BASE, max_get_retries=1))
        self.client_b = BroadcastClient(config=Configuration(api_key="bc_live_test_key_tenant_b", base_url=BASE, max_get_retries=1))

    def test_https_enforcement_and_redaction(self):
        with self.assertRaises(ValidationError):
            Configuration(api_key="bc_live_test_key", base_url="http://remote.example")
        with self.assertRaises(ValidationError):
            Configuration(api_key="bc_live_test_key", base_url="ftp://broadcast.blackt.uk")
        with self.assertRaises(ValidationError):
            Configuration(api_key="bc_live_test_key", base_url="https://user:pass@broadcast.blackt.uk")
        with self.assertRaises(AuthenticationError):
            Configuration(api_key="   ", base_url=BASE)
        self.assertNotIn("bc_live_test_key", repr(self.client_a))
        self.assertIn("[REDACTED]", repr(self.client_a))

    def test_public_and_authenticated_endpoints(self):
        self.assertEqual(self.client_a.health()["status"], "ok")
        self.assertTrue(len(self.client_a.get_types()["types"]) >= 1)
        self.assertTrue(len(self.client_a.get_languages()["languages"]) >= 1)
        res = self.client_a.broadcast.send({"token": "123:test", "type": "copymessage", "update": {}})
        self.assertEqual(res["campaign_id"], "cmp_new")
        self.assertEqual(self.client_a.broadcast.get_status("123456789")["bot_id"], "123456789")
        self.assertEqual(self.client_a.broadcast.stop(bot_id="123456789")["status"], 200)
        self.assertEqual(self.client_a.campaigns.list()["status"], 200)
        self.assertEqual(self.client_a.campaigns.get("cmp_1")["campaign"]["campaign_id"], "cmp_1")
        self.assertTrue(self.client_a.integrations.configure_cleanup(True, "https://cb.example", "sec")["enabled"])

    def test_multitenant_isolation(self):
        bots_a = self.client_a.bots.list()["bots"]
        bots_b = self.client_b.bots.list()["bots"]
        self.assertEqual(bots_a[0]["tenant_id"], "tenant_demo")
        self.assertEqual(bots_b[0]["tenant_id"], "tenant_beta")
        with self.assertRaises(AuthorizationError):
            self.client_a.broadcast.get_status("403bot")

    def test_redirect_blocked_and_non_idempotent_post_not_retried(self):
        with self.assertRaises(BroadcastError):
            self.client_a._http.request("GET", "/redirect-test")
        before = self.client_a._http.request("GET", "/_test/post500-count", auth=False)["count"]
        with self.assertRaises(ServerError):
            self.client_a.broadcast.send({"token": "123:test", "type": "trigger_500", "update": {}})
        after = self.client_a._http.request("GET", "/_test/post500-count", auth=False)["count"]
        self.assertEqual(after - before, 1, "POST /api/broadcast must NEVER be auto-retried")

    def test_rate_limit_malformed_json_and_webhooks(self):
        with self.assertRaises(RateLimitError) as cm:
            self.client_a.broadcast.get_status("429bot")
        self.assertEqual(cm.exception.retry_after, 1)
        with self.assertRaises(BroadcastError):
            self.client_a.broadcast.get_status("malformed")
        self.assertTrue(WebhookVerifier.verify_telegram_secret("whsec_abc", "whsec_abc"))
        self.assertFalse(WebhookVerifier.verify_telegram_secret("whsec_abc", "whsec_bad"))

if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(TestPythonSDKConformance)
    res = unittest.TextTestRunner(verbosity=0).run(suite)
    if not res.wasSuccessful():
        sys.exit(1)
    print("PYTHON_SDK_CONFORMANCE_PASS")
