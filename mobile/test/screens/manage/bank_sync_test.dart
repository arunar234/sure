import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/screens/manage/bank_sync_screen.dart';
import 'package:sure_mobile/services/bank_connections_service.dart';
import 'package:sure_mobile/theme/sure_theme.dart';

Map<String, dynamic> fidelity({int? interval = 15, bool failed = false}) => {
      'id': 'p1', 'provider': 'plaid', 'provider_type': 'PlaidItem', 'name': 'Fidelity', 'status': 'good', 'requires_update': false,
      'institution': {'name': 'Fidelity'}, 'accounts': {'total_count': 4, 'linked_count': 4},
      'sync': {'syncing': false, 'status_summary': '4 accounts synced', 'last_synced_at': DateTime.now().subtract(const Duration(minutes: 3)).toIso8601String(),
        'latest': failed ? {'status': 'failed', 'error': {'present': true, 'message': 'Sync failed'}} : {'status': 'completed', 'error': null}},
      'sync_schedule': {'interval_minutes': interval, 'next_run_at': null, 'options': [15, 30, 60, 120, 240, 360, 720]},
    };

void main() {
  test('parses a connection with its schedule and a failed sync', () {
    final c = BankConnection.fromJson(fidelity(failed: true));
    expect(c.intervalMinutes, 15);
    expect(c.intervalOptions, contains(720));
    expect(c.hasError, isTrue);
    expect(c.linkedCount, 4);
  });

  testWidgets('lists connections with schedule and last sync', (tester) async {
    final service = BankConnectionsService(client: MockClient((_) async => http.Response(jsonEncode({'data': [fidelity()]}), 200)));
    await tester.pumpWidget(MaterialApp(theme: SureTheme.light, home: BankSyncScreen(service: service, accessTokenLoader: () async => 't')));
    await tester.pumpAndSettle();
    expect(find.text('Fidelity'), findsOneWidget);
    expect(find.text('Every 15 min · synced 3 min ago'), findsOneWidget);
  });

  testWidgets('choosing a schedule sends it to the server', (tester) async {
    late http.Request sent;
    final service = BankConnectionsService(client: MockClient((r) async {
      sent = r;
      return http.Response(jsonEncode(fidelity(interval: 60)), 200);
    }));
    await tester.pumpWidget(MaterialApp(
      theme: SureTheme.light,
      home: BankConnectionScreen(connection: BankConnection.fromJson(fidelity()), service: service, accessTokenLoader: () async => 't'),
    ));
    await tester.scrollUntilVisible(find.text('Every hour'), 200);
    await tester.tap(find.text('Every hour'));
    await tester.pumpAndSettle();

    expect(sent.method, 'PATCH');
    expect(sent.url.path, '/api/v1/provider_connections/p1/schedule');
    expect(sent.url.queryParameters['provider_type'], 'PlaidItem');
    expect(jsonDecode(sent.body), {'interval_minutes': 60});
  });
}
