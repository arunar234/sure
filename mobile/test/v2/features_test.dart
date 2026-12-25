import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sure_mobile/models/account.dart';
import 'package:sure_mobile/providers/accounts_provider.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/api.dart';
import 'package:sure_mobile/v2/bills_screen.dart';
import 'package:sure_mobile/v2/spending_screen.dart';
import 'package:sure_mobile/v2/split_screen.dart';

String day(int fromNow) {
  final d = DateTime.now().add(Duration(days: fromNow));
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

Account card(String id, {Map<String, dynamic>? bill}) => Account.fromJson({
      'id': id, 'name': 'Card $id', 'balance': r'$321.70', 'currency': 'USD', 'account_type': 'credit_card', 'classification': 'liability', 'status': 'active', 'provider_name': 'plaid', 'card': bill,
    });

Map<String, dynamic> bill({int due = 9, double left = 340.43}) =>
    {'bill_known': true, 'statement_balance': 340.43, 'statement_remaining': left, 'minimum_payment': 25.0, 'due_date': day(due), 'apr': 30.24, 'overdue': false};

Map<String, dynamic> recurring(String id, String name, {String status = 'active', int next = 5, int cents = 2206}) =>
    {'id': id, 'name': name, 'amount_cents': cents, 'currency': 'USD', 'next_expected_date': day(next), 'last_occurrence_date': day(next - 30), 'status': status, 'occurrence_count': 3};

class FakeAccounts extends AccountsProvider {
  FakeAccounts(this.list);
  final List<Account> list;
  @override
  List<Account> get accounts => list;
}

Widget app(Widget home, {List<Account> accounts = const []}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AccountsProvider>(create: (_) => FakeAccounts(accounts)),
        ChangeNotifierProvider(create: (_) => PrivacyProvider(initialHidden: false)),
      ],
      child: MaterialApp(theme: SureTheme.dark, home: home),
    );

void main() {
  test('upcoming lists unpaid cards and bills by date, leaving out paid and missed ones', () {
    final items = UpcomingItem.from([
      card('late', bill: bill(due: 9)),
      card('paid', bill: bill(due: 3, left: 0)),
      card('unknown'),
    ], [
      RecurringBill.fromJson(recurring('r1', 'OpenAI', next: 5)),
      RecurringBill.fromJson(recurring('r2', 'Missed', next: -4)),
      RecurringBill.fromJson(recurring('r3', 'Paycheck', cents: -50000)),
      RecurringBill.fromJson(recurring('r4', 'Maybe', status: 'suggested')),
    ]);
    expect(items.map((i) => i.name), ['OpenAI', 'Card late']);
    expect(items.last.amount, 340.43);
    expect(UpcomingItem.from([card('a', bill: bill(due: 20))], const [], withinDays: 14), isEmpty);
  });

  test('due labels count in whole days', () {
    expect(card('x', bill: bill(due: 0)).card!.daysUntilDue(), 0);
    expect(dueLabel(0, DateTime.now()), 'Due today');
    expect(dueLabel(-1, DateTime.now()), '1 day late');
    expect(dueLabel(6, DateTime.now()), 'Due in 6 days');
  });

  testWidgets('bills shows what is due and tracks a suggestion', (tester) async {
    final sent = <String>[];
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      if (r.method == 'GET') {
        return http.Response(jsonEncode({'recurring_transactions': [recurring('r1', 'OpenAI'), recurring('r2', 'Cricket Cafe', status: sent.isEmpty ? 'suggested' : 'active')], 'pagination': {'total_pages': 1}}), 200);
      }
      sent.add('${r.method} ${r.url.path} ${r.body}');
      return http.Response('{}', 200);
    }));
    await tester.pumpWidget(app(BillsScreen(api: api), accounts: [card('7438', bill: bill()), card('5489')]));
    await tester.pumpAndSettle();

    expect(find.text('Card 7438'), findsOneWidget);
    expect(find.text('Due in 9 days'), findsOneWidget);
    expect(find.textContaining('No due date for Card 5489'), findsOneWidget);

    await tester.ensureVisible(find.text('Yes, track it'));
    await tester.tap(find.text('Yes, track it'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(sent.single, 'PATCH /api/v1/recurring_transactions/r2 {"recurring_transaction":{"status":"active"}}');
    expect(find.text('Do these repeat?'), findsNothing);
  });

  testWidgets('spending compares with usual only when there is enough history', (tester) async {
    Map<String, dynamic> body(bool comparable) => {
          'total': '500.0', 'normal_total': comparable ? '400.0' : null, 'comparable': comparable,
          'period': {'start_date': '2026-12-01', 'end_date': '2026-12-24'}, 'baseline_period': comparable ? {'start_date': '2026-10-10', 'end_date': '2026-11-30'} : null,
          'categories': [
            {'name': 'Groceries', 'color': '#30a46c', 'total': '300.0', 'normal': comparable ? '150.0' : null, 'subcategories': [
              {'name': 'Costco runs', 'total': '200.0', 'normal': null}, {'name': 'Groceries', 'total': '100.0', 'normal': null},
            ]},
          ],
        };
    for (final comparable in [true, false]) {
      await tester.pumpWidget(app(SpendingScreen(key: ValueKey(comparable), api: AuditorApi(token: 't', client: MockClient((_) async => http.Response(jsonEncode(body(comparable)), 200))))));
      await tester.pumpAndSettle();
      expect(find.text(r'$100 more than usual'), comparable ? findsOneWidget : findsNothing);
      expect(find.textContaining('Not enough history'), comparable ? findsNothing : findsOneWidget);
    }
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(find.text('Costco runs'), findsOneWidget);
  });

  testWidgets('a split balances itself and sends money-out amounts as positive', (tester) async {
    http.Request? sent;
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      sent = r;
      return http.Response('{}', 201);
    }));
    final t = FeedTransaction.fromJson({'id': 'x', 'date': '2026-11-28', 'name': 'Costco', 'signed_amount_cents': -8417, 'currency': 'USD', 'category': {'id': 'g', 'name': 'Groceries'}});
    await tester.pumpWidget(app(SplitScreen(transaction: t, api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();
    expect(sent, isNull, reason: 'the second part has no amount yet');

    await tester.enterText(find.byType(TextField).at(3), '30');
    await tester.pumpAndSettle();
    expect(find.text('54.17'), findsOneWidget);
    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();

    expect(sent!.url.path, '/api/v1/transactions/x/split');
    final parts = jsonDecode(sent!.body)['split']['splits'] as List;
    expect(parts.map((p) => p['amount']), ['54.17', '30.00']);
    expect(parts.first['category_id'], 'g');
  });

  testWidgets('spending points at unconfirmed transfers, and all can be confirmed at once', (tester) async {
    final left = {'a', 'b', 'c'};
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      if (r.url.path == '/api/v1/transfers') {
        return http.Response(jsonEncode({
          'transfers': [
            for (final id in left)
              {'id': id, 'date': '2026-12-01', 'amount': r'$1.00', 'outflow_transaction': {'name': 'Pay $id', 'account': {'name': 'Cash'}}, 'inflow_transaction': {'name': 'Paid', 'account': {'name': 'Card $id'}}},
          ],
          'pagination': {'total_pages': 1, 'total_count': left.length},
        }), 200);
      }
      if (r.method == 'POST') {
        left.remove(r.url.pathSegments[3]);
        return http.Response('{}', 200);
      }
      return http.Response(jsonEncode({'total': '10', 'comparable': false, 'categories': []}), 200);
    }));
    await tester.pumpWidget(app(SpendingScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 transfers to confirm'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Confirm all 3'));
    await tester.pumpAndSettle();
    expect(left, isEmpty);
    expect(find.text('All caught up.'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('to confirm'), findsNothing);
  });
}
