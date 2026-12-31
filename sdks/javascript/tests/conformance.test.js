import assert from "node:assert/strict";
import util from "node:util";
import { BroadcastClient, Configuration, WebhookVerifier, BroadcastError, AuthenticationError, AuthorizationError, ValidationError, RateLimitError, ServerError } from "../src/index.js";

const BASE = process.env.MOCK_BASE_URL || "http://127.0.0.1:18089";

assert.throws(() => new Configuration({ apiKey: "bc_live_test_key", baseUrl: "http://remote.example" }), ValidationError);
assert.throws(() => new Configuration({ apiKey: "bc_live_test_key", baseUrl: "ftp://broadcast.blackt.uk" }), ValidationError);
assert.throws(() => new Configuration({ apiKey: "   ", baseUrl: BASE }), AuthenticationError);

const clientA = new BroadcastClient({ apiKey: "bc_live_test_key", baseUrl: BASE, maxGetRetries: 1 });
const clientB = new BroadcastClient({ apiKey: "bc_live_test_key_tenant_b", baseUrl: BASE, maxGetRetries: 1 });
assert.ok(!util.inspect(clientA).includes("bc_live_test_key"));
assert.ok(!JSON.stringify(clientA).includes("bc_live_test_key"));

assert.equal((await clientA.health()).status, "ok");
assert.ok((await clientA.getTypes()).types.length >= 1);
assert.ok((await clientA.getLanguages()).languages.length >= 1);
assert.equal((await clientA.bots.list()).bots[0].tenant_id, "tenant_demo");
assert.equal((await clientB.bots.list()).bots[0].tenant_id, "tenant_beta");
assert.equal((await clientA.broadcast.send({ token: "123:t", type: "copymessage", update: {} })).campaign_id, "cmp_new");
assert.equal((await clientA.broadcast.getStatus("123456789")).bot_id, "123456789");
assert.equal((await clientA.broadcast.stop({ botId: "123456789" })).status, 200);
assert.equal((await clientA.campaigns.list()).status, 200);
assert.equal((await clientA.campaigns.get("cmp_1")).campaign.campaign_id, "cmp_1");
assert.equal((await clientA.integrations.configureCleanup(true, "https://cb.example", "sec")).enabled, true);

await assert.rejects(() => clientA.broadcast.getStatus("403bot"), AuthorizationError);
await assert.rejects(() => clientA.broadcast.getStatus("429bot"), (e) => e instanceof RateLimitError && e.retryAfter === 1);
await assert.rejects(() => clientA._req("GET", "/redirect-test"), BroadcastError);
await assert.rejects(() => clientA.broadcast.getStatus("malformed"), BroadcastError);

const before = (await clientA._req("GET", "/_test/post500-count", null, false)).count;
await assert.rejects(() => clientA.broadcast.send({ token: "123:t", type: "trigger_500", update: {} }), ServerError);
const after = (await clientA._req("GET", "/_test/post500-count", null, false)).count;
assert.equal(after - before, 1, "POST must NEVER be auto-retried");

assert.equal(WebhookVerifier.verifyTelegramSecret("whsec_abc", "whsec_abc"), true);
assert.equal(WebhookVerifier.verifyTelegramSecret("whsec_abc", "whsec_bad"), false);

console.log("JS_SDK_CONFORMANCE_PASS");
