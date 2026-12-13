import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/screens/manage/metals_screen.dart';
import 'package:sure_mobile/theme/sure_theme.dart';

final _body = {
  'currency': 'USD',
  'spot': {'gold': {'price': 3700.0, 'date': '2026-12-12'}, 'silver': {'price': 43.0, 'date': '2026-12-12'}},
  'items': [
    {'id': 'i1', 'metal': 'gold', 'description': 'Wedding bangles', 'weight': 40.0, 'unit': 'g', 'purity': 0.916,
      'paid_amount': 3000.0, 'bought_on': '2020-05-01', 'value': 4359.5},
  ],
  'total_value': 4359.5,
  'total_paid': 3000.0,
};

Widget _app(MetalsApi api) => ChangeNotifierProvider(
      create: (_) => PrivacyProvider(initialHidden: false),
      child: MaterialApp(theme: SureTheme.light, home: MetalsScreen(api: api, accessTokenLoader: () async => 't')),
    );

void main() {
  testWidgets('shows value, gain and items by metal', (tester) async {
    await tester.pumpWidget(_app(MetalsApi(client: MockClient((_) async => http.Response(jsonEncode(_body), 200)))));
    await tester.pumpAndSettle();

    expect(find.text('\$4,359.50'), findsWidgets);
    expect(find.text('+\$1,359.50 vs what you paid'), findsOneWidget);
    expect(find.text('Wedding bangles'), findsOneWidget);
    expect(find.textContaining('40 grams · 22k (916)'), findsOneWidget);
  });

  testWidgets('adds an item with weight, unit and purity', (tester) async {
    final sent = <http.Request>[];
    final api = MetalsApi(client: MockClient((r) async {
      sent.add(r);
      return http.Response(jsonEncode(r.method == 'POST' ? {'id': 'i2'} : _body), r.method == 'POST' ? 201 : 200);
    }));
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Silver'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'What is it?'), 'Silver bar');
    await tester.enterText(find.widgetWithText(TextField, 'Weight'), '10');
    await tester.tap(find.text('grams'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('troy oz').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final post = sent.singleWhere((r) => r.method == 'POST');
    final item = jsonDecode(post.body)['metal_item'] as Map;
    expect(item['metal'], 'silver');
    expect(item['description'], 'Silver bar');
    expect(item['weight'], 10);
    expect(item['unit'], 'ozt');
    expect(item['purity'], 0.999);
  });
}
