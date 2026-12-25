import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/screens/manage/categories_screen.dart';
import 'package:sure_mobile/screens/manage/merchants_screen.dart';
import 'package:sure_mobile/screens/manage/rules_screen.dart';
import 'package:sure_mobile/services/accounts_service.dart';
import 'package:sure_mobile/services/catalog_service.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/motion.dart';

final _categories = {
  'categories': [
    {'id': 'c1', 'name': 'Food & Drink', 'color': '#e99537', 'parent': null, 'subcategories_count': 1},
    {'id': 'c2', 'name': 'Restaurants', 'color': '#e99537', 'parent': {'id': 'c1', 'name': 'Food & Drink'}, 'subcategories_count': 0},
    {'id': 'c3', 'name': 'Travel', 'color': '#6471eb', 'parent': null, 'subcategories_count': 0},
  ],
  'pagination': {'page': 1, 'per_page': 100, 'total_count': 3, 'total_pages': 1},
};

final _merchants = [
  {'id': 'm1', 'name': 'Starbucks', 'type': 'ProviderMerchant', 'color': null, 'website_url': 'starbucks.com', 'logo_url': null},
  {'id': 'm2', 'name': 'Corner Cafe', 'type': 'FamilyMerchant', 'color': '#4da568', 'website_url': null, 'logo_url': null},
];

final _rule = {
  'id': 'r1',
  'name': null,
  'active': true,
  'effective_date': null,
  'conditions': [
    {'condition_type': 'transaction_name', 'operator': 'like', 'value': 'starbucks', 'sub_conditions': []},
  ],
  'actions': [
    {'action_type': 'set_transaction_category', 'value': 'c2'},
  ],
};

http.Response _route(http.Request r) {
  final path = r.url.path;
  if (path == '/api/v1/categories') return http.Response(jsonEncode(_categories), 200);
  if (path == '/api/v1/merchants') return http.Response(jsonEncode(_merchants), 200);
  if (path == '/api/v1/tags') return http.Response(jsonEncode([]), 200);
  if (path == '/api/v1/accounts') return http.Response(jsonEncode({'accounts': [], 'pagination': {'total_pages': 1}}), 200);
  if (path == '/api/v1/rules' && r.method == 'GET') {
    return http.Response(jsonEncode({'data': [_rule], 'meta': {'next_page': null}}), 200);
  }
  if (path.startsWith('/api/v1/rules/') && r.method == 'PATCH') {
    return http.Response(jsonEncode({'data': {..._rule, 'active': false}}), 200);
  }
  return http.Response('{}', 404);
}

Widget _app(Widget home) => MaterialApp(theme: SureTheme.light, home: home);

void main() {
  test('rules read as a sentence with names in place of ids', () {
    final rule = CatalogRule.fromJson(_rule);
    final lookups = RuleLookups(categories: (_categories['categories'] as List).map((c) => CatalogCategory.fromJson(c as Map<String, dynamic>)).toList());
    expect(describeCondition(rule.conditions.first, lookups), 'Name contains “starbucks”');
    expect(describeAction(rule.actions.first, lookups), 'Set category to Restaurants');
  });

  test('a server refusal surfaces its message', () async {
    final service = CatalogService(client: MockClient((_) async => http.Response(jsonEncode({'error': 'unprocessable_entity', 'message': 'Name has already been taken'}), 422)));
    expect(
      () => service.saveTag('t', name: 'Dup', color: '#e99537'),
      throwsA(isA<CatalogException>().having((e) => e.message, 'message', 'Name has already been taken')),
    );
  });

  test('saving a rule sends conditions and actions', () async {
    late http.Request sent;
    final service = CatalogService(client: MockClient((r) async {
      sent = r;
      return http.Response(jsonEncode({'data': _rule}), 201);
    }));
    await service.saveRule('t',
        conditions: const [RuleCondition(type: 'transaction_amount', operator: '>', value: '100')],
        actions: const [RuleAction(type: 'set_transaction_tags', value: ['t1', 't2'])]);
    final body = jsonDecode(sent.body)['rule'];
    expect(sent.method, 'POST');
    expect(body['conditions'].first, {'condition_type': 'transaction_amount', 'operator': '>', 'value': '100'});
    expect(body['actions'].first, {'action_type': 'set_transaction_tags', 'value': ['t1', 't2']});
  });

  testWidgets('categories list subcategories under their parent', (tester) async {
    final service = CatalogService(client: MockClient((r) async => _route(r)));
    await tester.pumpWidget(_app(CategoriesScreen(service: service, accessTokenLoader: () async => 't')));
    await tester.pumpAndSettle();
    expect(find.text('Food & Drink'), findsOneWidget);
    expect(find.text('Restaurants'), findsOneWidget);
    expect(find.text('Travel'), findsOneWidget);
    final parentY = tester.getTopLeft(find.text('Food & Drink')).dy;
    expect(tester.getTopLeft(find.text('Restaurants')).dy, greaterThan(parentY));
    expect(tester.getTopLeft(find.text('Travel')).dy, greaterThan(tester.getTopLeft(find.text('Restaurants')).dy));
  });

  testWidgets('merchants filter as you search', (tester) async {
    final service = CatalogService(client: MockClient((r) async => _route(r)));
    await tester.pumpWidget(_app(MerchantsScreen(service: service, accessTokenLoader: () async => 't')));
    await tester.pumpAndSettle();
    expect(find.text('Starbucks'), findsOneWidget);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'corner');
    await tester.pump();
    expect(find.text('Starbucks'), findsNothing);
    expect(find.text('Corner Cafe'), findsOneWidget);
  });

  testWidgets('rules show what they do and can be switched off', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((r) async {
      requests.add(r);
      return _route(r);
    });
    await tester.pumpWidget(_app(RulesScreen(
      service: CatalogService(client: client),
      accountsService: AccountsService(client: client),
      accessTokenLoader: () async => 't',
    )));
    await tester.pumpAndSettle();
    expect(find.text('If Name contains “starbucks”'), findsOneWidget);
    expect(find.text('Set category to Restaurants'), findsOneWidget);

    await tester.tap(find.byType(V2Switch));
    await tester.pumpAndSettle();
    final patch = requests.lastWhere((r) => r.method == 'PATCH');
    expect(patch.url.path, '/api/v1/rules/r1');
    expect(jsonDecode(patch.body), {'rule': {'active': false}});
  });
}
