import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sure_mobile/l10n/app_localizations.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/screens/amazon_screen.dart';
import 'package:sure_mobile/services/amazon_service.dart';
import 'package:sure_mobile/theme/sure_theme.dart';

import '../support/amazon_fixture.dart';

void main() {
  late List<Uri> requests;

  AmazonService service({int status = 200, Map<String, dynamic>? body}) {
    requests = [];
    return AmazonService(
      client: MockClient((request) async {
        requests.add(request.url);
        return http.Response(jsonEncode(body ?? amazonFixture()), status);
      }),
    );
  }

  Widget harness(AmazonService svc, {bool hidden = false}) {
    return ChangeNotifierProvider<PrivacyProvider>(
      create: (_) => PrivacyProvider(initialHidden: hidden),
      child: MaterialApp(
        theme: SureTheme.light,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AmazonScreen(service: svc, accessTokenLoader: () async => 'token'),
      ),
    );
  }

  test('parses the reconciliation response', () {
    final data = AmazonReconciliation.fromJson(amazonFixture());
    expect(data.accountNames, ['Arun', 'Lavanya']);
    expect(data.atRiskCount, 1);
    expect(data.rowsIn('missing').single.title, 'USB-C Cable 3-pack');
    expect(data.recentCaptures.single.added, 3);
  });

  testWidgets('shows money at risk and opens on the first non-empty bucket', (tester) async {
    await tester.pumpWidget(harness(service()));
    await tester.pumpAndSettle();

    expect(find.text(r'$41.43'), findsWidgets);
    expect(find.text('1 refund Amazon says it issued has no matching card credit.'), findsOneWidget);
    // First bucket with rows is "Not shipped".
    expect(find.text('Speaker Stands'), findsOneWidget);
    expect(find.text('USB-C Cable 3-pack'), findsNothing);

    await tester.tap(find.text('Missing credit (1)'));
    await tester.pumpAndSettle();
    expect(find.text('USB-C Cable 3-pack'), findsOneWidget);
    expect(find.text('No matching card credit found.'), findsOneWidget);
  });

  testWidgets('masks amounts in privacy mode', (tester) async {
    await tester.pumpWidget(harness(service(), hidden: true));
    await tester.pumpAndSettle();
    expect(find.text(r'$41.43'), findsNothing);
    expect(find.text(r'$••••'), findsWidgets);
  });

  testWidgets('toggling store card refunds refetches without them', (tester) async {
    final svc = service();
    await tester.pumpWidget(harness(svc));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(requests.last.queryParameters['store_card'], '0');
  });

  testWidgets('shows the empty state before anything is synced', (tester) async {
    await tester.pumpWidget(harness(service(body: {'accounts': [], 'buckets': [], 'rows': [], 'recent_captures': []})));
    await tester.pumpAndSettle();
    expect(find.text('Nothing synced from Amazon yet'), findsOneWidget);
  });

  testWidgets('explains an outdated server', (tester) async {
    await tester.pumpWidget(harness(service(status: 404)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Update the Auditor server'), findsOneWidget);
  });
}
