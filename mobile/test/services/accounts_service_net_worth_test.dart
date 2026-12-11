import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/services/accounts_service.dart';

void main() {
  test('sends only the net worth flag and returns the updated account', () async {
    late Map<String, dynamic> sent;
    final service = AccountsService(client: MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/accounts/a1');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({
        'id': 'a1', 'name': 'AMAZON RSU', 'balance': r'$1.00', 'currency': 'USD',
        'classification': 'asset', 'account_type': 'investment', 'exclude_from_net_worth': true,
      }), 200);
    }));

    final account = await service.setExcludeFromNetWorth(accessToken: 't', accountId: 'a1', exclude: true);

    expect(sent, {'exclude_from_net_worth': true});
    expect(account!.excludeFromNetWorth, isTrue);
  });

  test('returns null when the server refuses', () async {
    final service = AccountsService(client: MockClient((_) async => http.Response('{}', 403)));
    expect(await service.setExcludeFromNetWorth(accessToken: 't', accountId: 'a1', exclude: true), isNull);
  });
}
