<?php
require_once __DIR__.'/../src/Exceptions.php'; require_once __DIR__.'/../src/Configuration.php'; require_once __DIR__.'/../src/HttpTransport.php'; require_once __DIR__.'/../src/WebhookVerifier.php'; require_once __DIR__.'/../src/Services.php';
$c = new BroadcastSdk\BroadcastClient(new BroadcastSdk\Configuration(apiKey: getenv('BROADCAST_API_KEY') ?: 'bc_live_replace_me'));
print_r($c->health());
