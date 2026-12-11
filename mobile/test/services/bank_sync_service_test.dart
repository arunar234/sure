import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/services/bank_sync_service.dart';

void main() {
  BankSyncService service(List<Map<String, dynamic>> polls, {int startStatus = 202}) {
    var i = 0;
    return BankSyncService(
      pollInterval: Duration.zero,
      timeout: const Duration(seconds: 5),
      client: MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.path, '/api/v1/sync');
          return http.Response(jsonEncode({'id': 's1', 'status': 'pending'}), startStatus);
        }
        expect(request.url.path, '/api/v1/syncs/s1');
        return http.Response(jsonEncode({'data': polls[i++ < polls.length - 1 ? i - 1 : polls.length - 1]}), 200);
      }),
    );
  }

  test('waits until the server sync completes', () async {
    final ok = await service([
      {'status': 'syncing', 'terminal': false},
      {'status': 'completed', 'terminal': true},
    ]).syncAndWait(accessToken: 't');
    expect(ok, isTrue);
  });

  test('reports a failed sync', () async {
    final ok = await service([
      {'status': 'failed', 'terminal': true},
    ]).syncAndWait(accessToken: 't');
    expect(ok, isFalse);
  });

  test('reports a sync that could not start', () async {
    final ok = await service([], startStatus: 403).syncAndWait(accessToken: 't');
    expect(ok, isFalse);
  });
}
