<?php
declare(strict_types=1);
require_once __DIR__ . '/../src/Exceptions.php';
require_once __DIR__ . '/../src/Configuration.php';
require_once __DIR__ . '/../src/HttpTransport.php';
require_once __DIR__ . '/../src/Services.php';
require_once __DIR__ . '/../src/WebhookVerifier.php';

use BroadcastSdk\{BroadcastClient, Configuration, WebhookVerifier, BroadcastException, AuthenticationException, AuthorizationException, ValidationException, RateLimitException, ServerException};

$base = getenv('MOCK_BASE_URL') ?: 'http://127.0.0.1:18089';

// 1. HTTPS enforcement & empty key
foreach (['http://remote.example', 'ftp://broadcast.blackt.uk', 'https://u:p@broadcast.blackt.uk'] as $badUrl) {
    $threw = false;
    try { new Configuration('bc_live_test_key', $badUrl); } catch (ValidationException) { $threw = true; }
    assert($threw, "Expected ValidationException for $badUrl");
}
$threw = false;
try { new Configuration('  ', $base); } catch (AuthenticationException) { $threw = true; }
assert($threw, 'Expected AuthenticationException for empty key');

// 2. Dual-tenant isolation
$cfgA = new Configuration('bc_live_test_key', $base, 10, 5, 1);
$cfgB = new Configuration('bc_live_test_key_tenant_b', $base, 10, 5, 1);
assert($cfgA->__debugInfo()['apiKey'] === '[REDACTED]', 'API key must be redacted');
$clientA = new BroadcastClient($cfgA);
$clientB = new BroadcastClient($cfgB);

assert($clientA->health()['status'] === 'ok');
assert(count($clientA->getTypes()['types']) >= 1);
assert(count($clientA->getLanguages()['languages']) >= 1);
assert($clientA->bots->list()['bots'][0]['tenant_id'] === 'tenant_demo');
assert($clientB->bots->list()['bots'][0]['tenant_id'] === 'tenant_beta');
assert($clientA->broadcast->send(['token' => '123:t', 'type' => 'copymessage', 'update' => []])['campaign_id'] === 'cmp_new');
assert($clientA->broadcast->getStatus('123456789')['bot_id'] === '123456789');
assert($clientA->broadcast->stop('123456789')['status'] === 200);
assert($clientA->campaigns->list()['status'] === 200);
assert($clientA->campaigns->get('cmp_1')['campaign']['campaign_id'] === 'cmp_1');
assert($clientA->integrations->configureCleanup(true, 'https://cb.example', 'sec')['enabled'] === true);

// 3. 403 / 429 / Redirect / Non-idempotent POST / Malformed JSON
$threw = false;
try { $clientA->broadcast->getStatus('403bot'); } catch (AuthorizationException) { $threw = true; }
assert($threw, 'Expected 403 AuthorizationException');

$threw = false;
try { $clientA->broadcast->getStatus('429bot'); } catch (RateLimitException $e) { $threw = ($e->retryAfter === 1); }
assert($threw, 'Expected 429 RateLimitException with retryAfter=1');

$threw = false;
try { (new \BroadcastSdk\HttpTransport($cfgA))->request('GET', '/redirect-test'); } catch (BroadcastException $e) { $threw = ($e->statusCode === 302); }
assert($threw, 'Expected redirect blocked');

$t = new \BroadcastSdk\HttpTransport($cfgA);
$before = $t->request('GET', '/_test/post500-count', null, false)['count'];
$threw = false;
try { $clientA->broadcast->send(['token' => '123:t', 'type' => 'trigger_500', 'update' => []]); } catch (ServerException) { $threw = true; }
assert($threw, 'Expected ServerException on POST 500');
$after = $t->request('GET', '/_test/post500-count', null, false)['count'];
assert(($after - $before) === 1, 'POST must NEVER be auto-retried');

$threw = false;
try { $clientA->broadcast->getStatus('malformed'); } catch (BroadcastException) { $threw = true; }
assert($threw, 'Expected BroadcastException on malformed JSON');

assert(WebhookVerifier::verifyTelegramSecret('whsec_abc', 'whsec_abc') === true);
assert(WebhookVerifier::verifyTelegramSecret('whsec_abc', 'whsec_bad') === false);

echo "PHP_SDK_CONFORMANCE_PASS
";
