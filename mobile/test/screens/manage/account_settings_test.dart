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
import 'package:sure_mobile/screens/manage/account_settings_screen.dart';
import 'package:sure_mobile/screens/manage/manage_accounts_screen.dart';
import 'package:sure_mobile/services/accounts_service.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/motion.dart';

Map<String, dynamic> rsu({bool excluded = false, String status = 'active'}) => {
      'id': 'rsu', 'name': 'AMAZON RSU', 'balance': r'$50,000.00', 'currency': 'USD',
      'classification': 'asset', 'account_type': 'investment', 'status': status,
      'exclude_from_net_worth': excluded, 'exclude_from_reports': false,
      'linked': true, 'provider_name': 'plaid', 'syncing': false, 'institution_name': 'Fidelity',
    };

Widget app(Widget home) => ChangeNotifierProvider(
      create: (_) => PrivacyProvider(initialHidden: false),
      child: MaterialApp(
        theme: SureTheme.light,
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

void main() {
  testWidgets('turning off "Count in net worth" saves the exclusion', (tester) async {
    final requests = <http.Request>[];
    final service = AccountsService(client: MockClient((request) async {
      requests.add(request);
      return http.Response(jsonEncode(rsu(excluded: true)), 200);
    }));

    await tester.pumpWidget(app(AccountSettingsScreen(account: Account.fromJson(rsu()), service: service, accessTokenLoader: () async => 't')));
    await tester.tap(find.widgetWithText(V2SwitchTile, 'Count in net worth'));
    await tester.pumpAndSettle();

    expect(requests.single.method, 'PATCH');
    expect(jsonDecode(requests.single.body), {'exclude_from_net_worth': true});
    expect(tester.widget<V2SwitchTile>(find.widgetWithText(V2SwitchTile, 'Count in net worth')).value, isFalse);
  });

  testWidgets('sync now asks the server to sync the account', (tester) async {
    late http.Request sent;
    final service = AccountsService(client: MockClient((request) async {
      sent = request;
      return http.Response(jsonEncode(rsu()), 202);
    }));

    await tester.pumpWidget(app(AccountSettingsScreen(account: Account.fromJson(rsu()), service: service, accessTokenLoader: () async => 't')));
    await tester.tap(find.text('Sync from bank now'));
    await tester.pumpAndSettle();

    expect(sent.url.path, '/api/v1/accounts/rsu/sync');
    expect(find.text('Syncing…'), findsOneWidget);
  });

  testWidgets('the accounts list includes disabled accounts and says what is off', (tester) async {
    late Uri listed;
    final service = AccountsService(client: MockClient((request) async {
      listed = request.url;
      return http.Response(jsonEncode({
        'accounts': [rsu(excluded: true), {...rsu(), 'id': 'old', 'name': 'Old brokerage', 'status': 'disabled'}],
        'pagination': {'total_pages': 1},
      }), 200);
    }));

    await tester.pumpWidget(app(ManageAccountsScreen(service: service, accessTokenLoader: () async => 't')));
    await tester.pumpAndSettle();

    expect(listed.queryParameters['include_disabled'], 'true');
    expect(find.text('Fidelity · Not in net worth'), findsOneWidget);
    expect(find.text('Fidelity · Disabled'), findsOneWidget);
  });
}
