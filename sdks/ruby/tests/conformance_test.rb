require_relative '../lib/broadcast_sdk'
u = ENV['MOCK_API_URL'] || 'http://127.0.0.1:18089'
c = BroadcastSdk::Client.new(api_key: 'bc_live_test_key', base_url: u)
raise 'health' unless c.health['status'] == 'ok'
raise 'bots' unless c.list_bots['bots'].length == 1
raise 'status' unless c.get_status('123456789')['running'] == false
raise 'send' unless c.send_broadcast({ 'token' => '123456789:EXAMPLE', 'type' => 'copymessage', 'users_url' => 'https://example.com/u.txt', 'update' => { 'message' => { 'message_id' => 1, 'chat' => { 'id' => 1 } } } })['status'] == 200
raise 'stop' unless c.stop(bot_id: '123456789')['status'] == 200
raise 'campaigns' unless c.list_campaigns['campaigns'].length == 1
raise 'campaign get' unless c.get_campaign('cmp_1')['campaign']['campaign_id'] == 'cmp_1'
raise 'cleanup' unless c.configure_cleanup(enabled: true, callback_url: 'https://example.com/cb', secret: '1234567890abcdef')['enabled'] == true
raise 'redaction' if c.inspect.include?('bc_live_test_key')
begin; BroadcastSdk::Client.new(api_key: 'bc_live_bad', base_url: u).list_bots; raise 'expected 401'; rescue BroadcastSdk::AuthenticationError; end
begin; c.get_status('999999'); raise 'expected 404'; rescue BroadcastSdk::NotFoundError; end
raise 'wh' unless BroadcastSdk::Client.verify_webhook_secret('s','s') && !BroadcastSdk::Client.verify_webhook_secret('a','b')
puts 'RUBY_SDK_CONFORMANCE_PASS'
