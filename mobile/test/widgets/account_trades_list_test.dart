import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sure_mobile/l10n/app_localizations.dart';
import 'package:sure_mobile/models/account.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/services/trades_service.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/widgets/account_trades_list.dart';

void main() {
  final account = Account.fromJson({
    'id': 'acc1', 'name': 'Individual - TOD', 'balance': r'$1', 'currency': 'USD',
    'classification': 'asset', 'account_type': 'investment',
  });

  testWidgets('lists the account trades newest first, grouped by day', (tester) async {
    late Uri requested;
    final service = TradesService(client: MockClient((request) async {
      requested = request.url;
      return http.Response(jsonEncode({
        'trades': [
          {'id': 't1', 'date': '2026-12-07', 'name': 'ISHARES BITCOIN TRUST ETF - YOU BOUGHT', 'amount': r'$1,986.70',
           'qty': '74.2', 'price': r'$26.77', 'investment_activity_label': 'Buy', 'security': {'ticker': 'IBIT'}},
          {'id': 't2', 'date': '2026-12-04', 'name': 'MONEY MARKET - REDEMPTION', 'amount': r'-$1,457.61',
           'qty': '-1457.61', 'price': r'$1.00', 'investment_activity_label': 'Sell', 'security': {'ticker': 'SPAXX'}},
        ],
        'pagination': {'page': 1, 'total_pages': 1},
      }), 200);
    }));

    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => PrivacyProvider(initialHidden: false),
      child: MaterialApp(
        theme: SureTheme.light,
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: AccountTradesList(account: account, service: service, accessTokenLoader: () async => 'tok')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(requested.queryParameters['account_id'], 'acc1');
    expect(find.text('ISHARES BITCOIN TRUST ETF - YOU BOUGHT'), findsOneWidget);
    expect(find.text(r'$1,986.70'), findsOneWidget);
    expect(find.text('IBIT'), findsOneWidget);
    expect(find.textContaining('Buy'), findsOneWidget);
    expect(find.text('DEC 7, 2026'), findsOneWidget);
  });
}
