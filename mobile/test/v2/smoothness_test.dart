import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sure_mobile/providers/accounts_provider.dart';
import 'package:sure_mobile/providers/auth_provider.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/home_screen.dart';
import 'package:sure_mobile/v2/ui.dart';

class _SignedIn extends AuthProvider {
  @override
  Future<String?> getValidAccessToken() async => 'token';
}

/// Nothing saved on the phone, and no storage plugins in a test to look in.
class _NoAccounts extends AccountsProvider {
  @override
  Future<bool> fetchAccounts({required String accessToken, bool forceSync = false}) async => true;
}

/// Home, with two months of net worth and a few charges behind it.
Future<http.Response> _server(http.Request r) async {
  final body = switch (r.url.path) {
    '/api/v1/balance_sheet' => {
        'net_worth_series': {
          'values': [for (var i = 0; i < 60; i++) {'date': '2026-${i < 30 ? 10 : 11}-${(i % 30 + 1).toString().padLeft(2, '0')}', 'value': 1000 + i * 10}],
        },
      },
    '/api/v1/transactions' => {
        'transactions': [for (var i = 0; i < 6; i++) {'id': '$i', 'date': '2026-11-20', 'name': 'Shop $i', 'signed_amount_cents': -100 * i, 'currency': 'USD'}],
        'pagination': {'total_pages': 1, 'total_count': 6},
      },
    _ => <String, dynamic>{},
  };
  return http.Response(jsonEncode(body), 200);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('dragging along the net worth chart only rebuilds the header', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>(create: (_) => _SignedIn()),
          ChangeNotifierProvider<AccountsProvider>(create: (_) => _NoAccounts()),
          ChangeNotifierProvider(create: (_) => PrivacyProvider(initialHidden: false)),
        ],
        child: MaterialApp(theme: SureTheme.dark, home: const V2HomeScreen()),
      ));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final chart = find.byType(V2LineChart);
      expect(chart, findsOneWidget);
      final box = tester.getRect(chart);

      var rebuilt = 0;
      final finger = await tester.startGesture(box.centerLeft + const Offset(20, 0));
      await finger.moveBy(const Offset(30, 0));
      await tester.pump();
      debugOnRebuildDirtyWidget = (_, __) => rebuilt++;
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 8));
      }
      debugOnRebuildDirtyWidget = null;
      await finger.up();
      // It was 346 when the whole of Home followed the finger.
      expect(rebuilt / 20, lessThan(30), reason: 'widgets rebuilt per step');
      for (var i = 0; i < 70; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }, () => MockClient(_server));
  });
}
