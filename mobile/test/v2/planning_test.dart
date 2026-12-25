import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sure_mobile/providers/accounts_provider.dart';
import 'package:sure_mobile/providers/privacy_provider.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/alerts_screen.dart';
import 'package:sure_mobile/v2/api.dart';
import 'package:sure_mobile/v2/bills_screen.dart';
import 'package:sure_mobile/v2/goals_screen.dart';
import 'package:sure_mobile/v2/home_screen.dart';
import 'package:sure_mobile/v2/tax_year_screen.dart';
import 'package:sure_mobile/v2/transaction_extras.dart';
import 'package:sure_mobile/v2/ui.dart';
import 'package:sure_mobile/v2/vesting_screen.dart';

Widget app(Widget home) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AccountsProvider>(create: (_) => AccountsProvider()),
        ChangeNotifierProvider(create: (_) => PrivacyProvider(initialHidden: false)),
      ],
      child: MaterialApp(theme: SureTheme.dark, home: home),
    );

/// A server that remembers what it was sent and answers GETs from [replies].
class FakeServer {
  FakeServer(this.replies);
  final Map<String, dynamic> replies;
  final List<String> sent = [];
  late final api = AuditorApi(token: 't', client: MockClient((r) async {
    final path = r.url.path.replaceFirst('/api/v1/', '');
    if (r.method != 'GET') sent.add('${r.method} $path ${r.headers['content-type']?.startsWith('multipart') ?? false ? '(file)' : r.body}');
    if (r.method == 'GET') sent.add('GET $path${r.url.hasQuery ? '?${Uri.decodeComponent(r.url.query)}' : ''}');
    final reply = replies['${r.method} $path'] ?? replies[path];
    if (reply is List<int>) return http.Response.bytes(reply, 200);
    return http.Response(jsonEncode(reply is Function ? reply() : reply ?? {}), r.method == 'POST' ? 201 : 200);
  }));
}

final settings = {'large_charge': true, 'payment_due': true, 'refund_missing': true, 'connection_broken': true, 'low_balance': false, 'large_charge_over': 200, 'low_balance_under': 500, 'show_details': true};

/// Lets real file reads and writes finish between frames, however long they
/// take on a busy machine, until [done].
Future<void> settleFiles(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('alerts lists what happened and marks it read', (tester) async {
    final server = FakeServer({
      'alerts': {
        'unread': 1, 'push_ready': false, 'push_registered': false, 'settings': settings,
        'alerts': [
          {'id': 'a1', 'kind': 'large_charge', 'title': r'$412.10 at Costco', 'body': 'Card 7438', 'data': {'transaction_id': 't1'}, 'read_at': null, 'created_at': DateTime.now().toUtc().toIso8601String()},
        ],
      },
    });
    await tester.pumpWidget(app(AlertsScreen(api: server.api)));
    await tester.pumpAndSettle();
    expect(find.text(r'$412.10 at Costco'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('New')), findsOneWidget);
    expect(server.sent, contains('POST alerts/read {}'));
  });

  testWidgets('an alert about a bill opens Bills', (tester) async {
    final server = FakeServer({});
    await tester.pumpWidget(app(Builder(builder: (c) => TextButton(onPressed: () => openAlertTarget(c, {'recurring_transaction_id': 'r1'}, server.api), child: const Text('go')))));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BillsScreen), findsOneWidget);
  });

  testWidgets('alert settings change one thing at a time, and explain missing push', (tester) async {
    final server = FakeServer({
      'alerts': {'unread': 0, 'push_ready': false, 'push_registered': false, 'settings': settings, 'alerts': []},
      'PATCH alerts/settings': {'settings': settings},
    });
    await tester.pumpWidget(app(AlertSettingsScreen(api: server.api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not set up yet'), findsOneWidget);
    expect(find.text('Under'), findsNothing, reason: 'low balance alerts are off');

    await tester.ensureVisible(find.text('Bills coming due'));
    await tester.pump();
    await tester.tap(find.text('Bills coming due'));
    await tester.pumpAndSettle();
    expect(server.sent.last, 'PATCH alerts/settings {"settings":{"payment_due":false}}');

    await tester.ensureVisible(find.text('At or over'));
    await tester.pump();
    await tester.tap(find.text('At or over'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '350');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(server.sent.last, 'PATCH alerts/settings {"settings":{"large_charge_over":350}}');
  });

  Map<String, dynamic> goal(String id, String name, {String state = 'active', String status = 'on_track'}) => {
        'id': id, 'name': name, 'color': '#0A84FF', 'currency': 'USD', 'state': state, 'status': status, 'target_amount': 10000, 'target_date': '2027-06-01',
        'saved': 4000, 'remaining': 6000, 'percent': 40, 'monthly_needed': 1000, 'monthly_pace': 1200, 'accounts': [{'id': 'sav', 'name': 'Savings', 'allocated': 4000}],
      };

  testWidgets('goals shows progress and saves a new one', (tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    addTearDown(tester.view.reset);
    final server = FakeServer({
      'GET goals': {'goals': [goal('g1', 'Japan trip'), goal('g2', 'Old car', state: 'completed', status: 'completed')], 'accounts': [{'id': 'sav', 'name': 'Savings', 'balance': 9000}, {'id': 'chk', 'name': 'Checking', 'balance': 2000}]},
      'POST goals': goal('g3', 'Fund'),
    });
    await tester.pumpWidget(app(GoalsScreen(api: server.api)));
    await tester.pumpAndSettle();
    expect(find.text('On track'), findsOneWidget);
    expect(find.textContaining(r'by Jun 2027 · needs $1,000 a month'), findsOneWidget);
    expect(find.text('Old car'), findsOneWidget);

    await tester.tap(find.byTooltip('Add a goal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add goal'));
    await tester.pumpAndSettle();
    expect(find.text('Give it a name.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Fund');
    await tester.enterText(find.widgetWithText(TextField, 'Target'), '12,000');
    await tester.tap(find.text('Savings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'All of it'), '2500');
    await tester.tap(find.text('Add goal'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final body = jsonDecode(server.sent.firstWhere((s) => s.startsWith('POST goals')).split(' ').skip(2).join(' '))['goal'];
    expect(body, containsPair('target_amount', '12000.00'));
    expect(body['account_ids'], ['sav']);
    expect(body['allocations'], {'sav': '2500.00'});
    expect(find.byType(GoalEditor), findsNothing);
  });

  testWidgets('a goal can be paused from its menu', (tester) async {
    final server = FakeServer({'GET goals': {'goals': [goal('g1', 'Japan trip')], 'accounts': []}, 'POST goals/g1/transition': goal('g1', 'Japan trip')});
    await tester.pumpWidget(app(GoalsScreen(api: server.api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options for Japan trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(server.sent, contains('POST goals/g1/transition {"event":"pause"}'));
  });

  Map<String, dynamic> plan(List<Map<String, dynamic>> vests) => {
        'today': '2026-12-24',
        'grants': [
          {'symbol': 'AMZN', 'price': 200.0, 'price_date': '2026-12-24', 'withholding_rate': 0.25, 'withholding_known': true, 'unvested_shares': 100.0, 'can_project': true, 'vests': vests},
        ],
      };
  Map<String, dynamic> vest(String id, String on, String source, {double shares = 80, double? value, double? tax}) =>
      {'id': id, 'symbol': 'AMZN', 'vests_on': on, 'source': source, 'shares': shares, 'price': null, 'value': value, 'tax_withheld': tax};

  testWidgets('vesting fills in dates from the pattern and shows the after-tax amount', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.reset);
    final past = vest('v1', '2026-11-16', 'detected', value: 21136, tax: 5192);
    final server = FakeServer({
      'GET stock_vests': plan([past]),
      'POST stock_vests/project': plan([past, vest('v2', '2027-02-16', 'projected'), vest('v3', '2027-05-17', 'projected', shares: 20)]),
    });
    await tester.pumpWidget(app(VestingScreen(api: server.api)));
    await tester.pumpAndSettle();
    expect(find.text('100 shares of AMZN still to vest'), findsOneWidget);
    expect(find.text(r'80 shares · $5,192 tax held back'), findsOneWidget);

    await tester.tap(find.text('Fill in the dates'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Feb 16, 2027 · 80 shares'), findsOneWidget);
    expect(find.text(r'About $12,000 after tax'), findsOneWidget, reason: '80 × 200, less a quarter');
    expect(find.textContaining('still to vest'), findsNothing);
    expect(find.textContaining('estimated date'), findsNWidgets(2));
  });

  Map<String, dynamic> taxes({bool ira = false}) => {
        'year': 2026,
        'accounts': [{'id': 'ind', 'name': 'Individual', 'included': true}, {'id': 'ira', 'name': 'Traditional IRA', 'included': ira}],
        'sales': {'count': 3, 'proceeds': 9000.0, 'known_gain': -150.0, 'unknown_count': 1, 'unknown_proceeds': 4000.0},
        'dividends': {'total': 120.0}, 'interest': {'total': 30.0}, 'withheld': {'total': 0.0},
        'vests': {'count': 2, 'value': 36000.0, 'tax_withheld': 8800.0}, 'spending': [], 'tagged': {'total': 0.0, 'count': 0},
      };

  testWidgets('tax year warns about unknown costs, switches accounts and exports them', (tester) async {
    tester.view.physicalSize = const Size(1200, 3400);
    addTearDown(tester.view.reset);
    final year = DateTime.now().month <= 4 ? DateTime.now().year - 1 : DateTime.now().year;
    final server = FakeServer({'tax_years/$year': taxes(), 'tax_years/$year/export': [80, 75, 3, 4]});
    String? shared;
    List<int>? contents;
    await tester.pumpWidget(app(TaxYearScreen(api: server.api, share: (path) async {
      shared = path;
      contents = File(path).readAsBytesSync();
    })));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 sale is missing the purchase price'), findsOneWidget);
    expect(find.text('−\$150'), findsOneWidget);

    await tester.ensureVisible(find.text('Traditional IRA'));
    await tester.pump();
    await tester.tap(find.text('Traditional IRA'));
    await tester.pumpAndSettle();
    expect(server.sent.last, 'GET tax_years/$year?account_ids[]=ind&account_ids[]=ira');

    await tester.ensureVisible(find.text('Export $year'));
    await tester.pump();
    await tester.tap(find.text('Export $year'));
    await settleFiles(tester, () => shared != null && !File(shared!).existsSync());
    expect(server.sent.last, 'GET tax_years/$year/export?account_ids[]=ind&account_ids[]=ira');
    expect(shared, endsWith('auditor-taxes-$year.zip'));
    expect(contents, [80, 75, 3, 4]);
    expect(File(shared!).existsSync(), isFalse, reason: 'no copy is left behind');
  });

  testWidgets('a charge shows its Amazon items and takes a receipt', (tester) async {
    var receipts = <Map<String, dynamic>>[];
    final server = FakeServer({
      'GET transactions/t1': () => {
            'id': 't1', 'attachments': receipts,
            'amazon_order': {'order_number': '113-1', 'ordered_on': '2026-12-20', 'total': 42.5, 'whole_foods': false, 'items': [{'title': 'USB-C cable', 'price': 12.5, 'status': 'Delivered'}]},
          },
      'POST transactions/t1/attachments': () {
        receipts = [{'id': 'r1', 'filename': 'receipt.pdf', 'content_type': 'application/pdf'}];
        return receipts.first;
      },
    });
    final photo = File('${Directory.systemTemp.createTempSync('receipt').path}/receipt.pdf')..writeAsBytesSync([37, 80, 68, 70]);
    await tester.pumpWidget(app(Scaffold(body: TransactionExtrasView(transactionId: 't1', hidden: false, color: Colors.black, api: server.api, pick: (_) async => photo.path))));
    await tester.pumpAndSettle();
    expect(find.text('USB-C cable'), findsOneWidget);
    expect(find.text(r'ordered Dec 20 · $42.50'), findsOneWidget);

    await tester.tap(find.byTooltip('Add a receipt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a photo'));
    await settleFiles(tester, () => !photo.existsSync());
    expect(server.sent, contains('POST transactions/t1/attachments (file)'));
    expect(find.bySemanticsLabel('Receipt receipt.pdf'), findsOneWidget);
    expect(photo.existsSync(), isFalse, reason: 'the picked copy is cleaned up');
  });

  test('the widget gets a short line that ends on today', () {
    final series = [for (var i = 0; i < 365; i++) SeriesPoint(DateTime(2026).add(Duration(days: i)), 1000.0 + i)];
    final snapshot = widgetSnapshot(series: series, period: '1Y', upcoming: [UpcomingItem(name: 'Rent', due: DateTime(2027, 1, 1), amount: null)], hidden: true);
    expect((snapshot['line'] as List).length, lessThan(45));
    expect((snapshot['line'] as List).last, 1364.0);
    expect(snapshot['change'], 364.0);
    expect(snapshot['upcoming'], [{'name': 'Rent', 'due': '2027-01-01'}]);
    expect(jsonEncode(snapshot), contains('"hidden":true'));
  });

  test('goal words match its state', () {
    expect(goalPlan(Goal.fromJson({...goal('g', 'x'), 'target_date': null, 'monthly_needed': null})), '');
    expect(V2.money(1000, decimals: 0), r'$1,000');
  });
}
