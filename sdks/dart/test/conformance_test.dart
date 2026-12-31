import 'dart:io';
import '../lib/broadcast_sdk.dart';
Future<void> main() async {
  final u = Platform.environment['MOCK_API_URL'] ?? 'http://127.0.0.1:18089';
  final c = BroadcastClient(apiKey: 'bc_live_test_key', baseUrl: u);
  if ((await c.health())['status'] != 'ok') throw Exception('health');
  if (((await c.listBots())['bots'] as List).length != 1) throw Exception('bots');
  if ((await c.getStatus('123456789'))['running'] != false) throw Exception('status');
  if ((await c.sendBroadcast({'token': '123456789:EXAMPLE', 'type': 'copymessage'}))['status'] != 200) throw Exception('send');
  if ((await c.stop('123456789'))['status'] != 200) throw Exception('stop');
  if (((await c.listCampaigns())['campaigns'] as List).length != 1) throw Exception('campaigns');
  if ((await c.getCampaign('cmp_1'))['campaign']['campaign_id'] != 'cmp_1') throw Exception('campaign get');
  if ((await c.configureCleanup(true, url: 'https://example.com/cb', secret: '1234567890abcdef'))['enabled'] != true) throw Exception('cleanup');
  if (c.toString().contains('bc_live_test_key')) throw Exception('redaction');
  try { await BroadcastClient(apiKey: 'bc_live_bad', baseUrl: u).listBots(); throw Exception('expected 401'); }
  on BroadcastApiException catch (e) { if (e.statusCode != 401) rethrow; }
  try { await c.getStatus('999999'); throw Exception('expected 404'); }
  on BroadcastApiException catch (e) { if (e.statusCode != 404) rethrow; }
  if (!BroadcastClient.verifyWebhookSecret('sec', 'sec') || BroadcastClient.verifyWebhookSecret('a', 'b')) throw Exception('wh');
  print('DART_SDK_CONFORMANCE_PASS');
}
