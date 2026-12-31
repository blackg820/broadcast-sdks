<?php
declare(strict_types=1);
namespace BroadcastSdk;
final class BroadcastService {
    public function __construct(private readonly HttpTransport $http) {}
    public function send(array $p): array { $p['process'] ??= 'run'; return $this->http->request('POST', '/api/broadcast', $p); }
    public function getStatus(string $botId, string $lang = 'en'): array { return $this->http->request('GET', '/api/status/' . rawurlencode($botId) . '?lang=' . rawurlencode($lang)); }
    public function stop(?string $botId = null, ?string $token = null, string $lang = 'en'): array {
        $b = ['lang' => $lang]; if ($botId !== null) { $b['bot_id'] = $botId; } if ($token !== null) { $b['token'] = $token; }
        return $this->http->request('POST', '/api/stop', $b);
    }
}
final class BotService { public function __construct(private readonly HttpTransport $http) {} public function list(): array { return $this->http->request('GET', '/api/bots'); } }
final class CampaignService {
    public function __construct(private readonly HttpTransport $http) {}
    public function list(): array { return $this->http->request('GET', '/api/campaigns'); }
    public function get(string $id): array { return $this->http->request('GET', '/api/campaigns/' . rawurlencode($id)); }
}
final class IntegrationService {
    public function __construct(private readonly HttpTransport $http) {}
    public function configureCleanup(bool $enabled, string $url = '', string $secret = ''): array {
        return $this->http->request('PUT', '/api/integrations/cleanup', ['enabled' => $enabled, 'callback_url' => $url, 'secret' => $secret]);
    }
}
final class BroadcastClient {
    public readonly BroadcastService $broadcast;
    public readonly BotService $bots;
    public readonly CampaignService $campaigns;
    public readonly IntegrationService $integrations;
    private readonly HttpTransport $http;
    public function __construct(?Configuration $config = null) {
        $this->http = new HttpTransport($config ?? new Configuration());
        $this->broadcast = new BroadcastService($this->http);
        $this->bots = new BotService($this->http);
        $this->campaigns = new CampaignService($this->http);
        $this->integrations = new IntegrationService($this->http);
    }
    public function health(): array { return $this->http->request('GET', '/health', null, false); }
    public function types(string $lang = 'en'): array { return $this->http->request('GET', '/api/types?lang=' . rawurlencode($lang), null, false); }
    public function languages(): array { return $this->http->request('GET', '/api/languages', null, false); }
}
