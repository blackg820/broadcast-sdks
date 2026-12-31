using System;
using System.Net.Http;
using BroadcastSdk;

var u = Environment.GetEnvironmentVariable("MOCK_API_URL") ?? "http://127.0.0.1:18089";
using var c = new BroadcastClient("bc_live_test_key", u);
using var cB = new BroadcastClient("bc_live_test_key_tenant_b", u);

if (!(await c.HealthAsync()).Contains("ok")) throw new Exception("health");
if (!(await c.GetTypesAsync()).Contains("copymessage")) throw new Exception("types");
if (!(await c.GetLanguagesAsync()).Contains("en")) throw new Exception("languages");
if (!(await c.ListBotsAsync()).Contains("tenant_demo")) throw new Exception("bots tenant A");
if (!(await cB.ListBotsAsync()).Contains("tenant_beta")) throw new Exception("bots tenant B");
if (!(await c.GetStatusAsync("123456789")).Contains("false")) throw new Exception("status");
if (!(await c.SendBroadcastAsync(new { token = "123456789:EXAMPLE", type = "copymessage", process = "run" })).Contains("cmp_new")) throw new Exception("send");
if (!(await c.StopAsync("123456789")).ToLowerInvariant().Contains("stop")) throw new Exception("stop");
if (!(await c.ListCampaignsAsync()).Contains("cmp_1")) throw new Exception("campaigns");
if (!(await c.GetCampaignAsync("cmp_1")).Contains("cmp_1")) throw new Exception("campaign get");
if (!(await c.ConfigureCleanupAsync(true, "https://example.com/cb", "1234567890abcdef")).Contains("true")) throw new Exception("cleanup");
if (c.ToString().Contains("bc_live_test_key")) throw new Exception("redaction");

try { using var badUrl = new BroadcastClient("bc_live_test_key", "http://remote.example"); throw new Exception("expected https enforcement"); }
catch (ArgumentException) {}
try { await c.RequestAsync(HttpMethod.Get, "/redirect-test"); throw new Exception("expected redirect blocked"); }
catch (BroadcastApiException e) when (e.StatusCode == 302) {}
try { using var bad = new BroadcastClient("bc_live_bad", u); await bad.ListBotsAsync(); throw new Exception("expected 401"); }
catch (BroadcastApiException e) when (e.StatusCode == 401) {}
try { await c.GetStatusAsync("999999"); throw new Exception("expected 404"); }
catch (BroadcastApiException e) when (e.StatusCode == 404) {}

if (!BroadcastClient.VerifyWebhookSecret("sec", "sec") || BroadcastClient.VerifyWebhookSecret("a", "b")) throw new Exception("wh");
Console.WriteLine("CSHARP_SDK_CONFORMANCE_PASS");
