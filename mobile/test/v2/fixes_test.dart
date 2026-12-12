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
import 'package:sure_mobile/v2/transaction_sheet.dart';
import 'package:sure_mobile/v2/transfer_review_screen.dart';
import 'package:sure_mobile/v2/ui.dart';

void main() {
  test('a holding with a zero average cost has no gain instead of crashing', () {
    const h = Holding(ticker: 'AMZN', name: 'Amazon', qty: 1387.979, price: 249.89, value: 346842.07, avgCost: 0);
    expect(h.hasCost, isFalse);
    expect(h.gain, isNull);
    expect(h.gainPercent, isNull);
  });

  test('readable() lifts a dark purple to at least 4.5:1 on the dark card', () {
    const card = Color(0xFF1C1C1E);
    const purple = Color(0xFF6E3AA6);
    expect(V2.contrast(purple, card), lessThan(4.5));
    expect(V2.contrast(V2.readable(purple, card), card), greaterThanOrEqualTo(4.5));
    expect(V2.contrast(V2.readable(const Color(0xFF30D158), Colors.white), Colors.white), greaterThanOrEqualTo(4.5));
  });

  testWidgets('a confirmed transfer shows as one From → To row', (tester) async {
    final t = FeedTransaction.fromJson({
      'id': '1', 'date': '2026-12-03', 'name': 'To Personal Savings', 'signed_amount_cents': -145183, 'currency': 'USD',
      'account': {'id': 'c', 'name': 'Checking'}, 'kind': 'funds_movement',
      'transfer': {'id': 'tr', 'status': 'confirmed', 'other_account': {'name': 'Savings'}},
    });
    expect(t.isConfirmedTransfer, isTrue);
    await tester.pumpWidget(MaterialApp(theme: SureTheme.dark, home: Scaffold(body: V2TransactionRow(t: t, hidden: false, mergeTransfer: true))));
    expect(find.text('Checking → Savings'), findsOneWidget);
    expect(find.text('Transfer'), findsOneWidget);
    expect(find.text(r'$1,451.83'), findsOneWidget);
  });

  testWidgets('confirming a suggested transfer removes it from the list', (tester) async {
    final calls = <String>[];
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      if (r.method == 'GET') {
        return http.Response(jsonEncode({
          'transfers': [{
            'id': 'tr1', 'date': '2026-12-03', 'amount': r'$1,451.83',
            'outflow_transaction': {'name': 'To Personal Savings', 'account': {'name': 'Checking'}},
            'inflow_transaction': {'name': 'From Personal Checking', 'account': {'name': 'Savings'}},
          }],
          'pagination': {'total_pages': 1, 'total_count': 1},
        }), 200);
      }
      return http.Response(jsonEncode({'id': 'tr1', 'status': 'confirmed'}), 200);
    }));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => PrivacyProvider(initialHidden: false),
      child: MaterialApp(theme: SureTheme.light, home: TransferReviewScreen(api: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Checking → Savings'), findsOneWidget);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(calls, contains('POST /api/v1/transfers/tr1/confirm'));
    expect(find.text('Checking → Savings'), findsNothing);
    expect(find.text('All caught up.'), findsOneWidget);
  });

  testWidgets('the transaction sheet names the account and its bank', (tester) async {
    final accounts = _FakeAccounts([
      Account.fromJson({'id': 'wf', 'name': 'Individual Cash Account', 'balance': r'$1', 'currency': 'USD', 'account_type': 'depository',
        'institution_name': 'Wealthfront', 'mask': '4624'}),
    ]);
    final t = FeedTransaction.fromJson({'id': '1', 'date': '2026-12-11', 'name': 'Amazon - Payments Deposit', 'signed_amount_cents': 17224,
      'currency': 'USD', 'account': {'id': 'wf', 'name': 'Individual Cash Account'}, 'merchant': {'name': 'Amazon'}});
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => PrivacyProvider(initialHidden: false)),
        ChangeNotifierProvider<AccountsProvider>.value(value: accounts),
      ],
      child: MaterialApp(theme: SureTheme.dark, home: Builder(builder: (context) => Scaffold(body: TextButton(onPressed: () => showTransactionSheet(context, t), child: const Text('open'))))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Account'), findsOneWidget);
    expect(find.text('Individual Cash Account'), findsOneWidget);
    expect(find.text('Wealthfront ••4624'), findsOneWidget);
  });
}

class _FakeAccounts extends AccountsProvider {
  _FakeAccounts(this._list);
  final List<Account> _list;
  @override
  List<Account> get accounts => _list;
}
