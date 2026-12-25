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
import 'package:sure_mobile/v2/api.dart';
import 'package:sure_mobile/v2/filter_sheet.dart';
import 'package:sure_mobile/v2/forecast_screen.dart';
import 'package:sure_mobile/v2/history_screen.dart';
import 'package:sure_mobile/v2/investments_screen.dart';
import 'package:sure_mobile/v2/recap_screen.dart';
import 'package:sure_mobile/v2/sort_screen.dart';
import 'package:sure_mobile/v2/transactions_screen.dart';
import 'package:sure_mobile/v2/ui.dart';

Widget app(Widget home, {bool still = false}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(create: (_) => AuthProvider()),
        ChangeNotifierProvider<AccountsProvider>(create: (_) => AccountsProvider()),
        ChangeNotifierProvider(create: (_) => PrivacyProvider(initialHidden: false)),
      ],
      child: MaterialApp(
        theme: SureTheme.dark,
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
        home: home,
      ),
    );

/// Answers from [replies], by path; a function gets the request.
class FakeServer {
  FakeServer(this.replies);
  final Map<String, dynamic> replies;
  final List<String> sent = [];
  bool refuse = false;
  late final api = AuditorApi(token: 't', client: MockClient((r) async {
    final path = r.url.path.replaceFirst('/api/v1/', '');
    sent.add('${r.method} $path${r.url.hasQuery ? '?${Uri.decodeComponent(r.url.query)}' : ''}${r.body.isEmpty ? '' : ' ${r.body}'}');
    if (r.method != 'GET' && refuse) return http.Response(jsonEncode({'error': 'x', 'message': 'Not now'}), 422);
    final reply = replies['${r.method} $path'] ?? replies[path];
    return http.Response(jsonEncode(reply is Function ? reply(r) : reply ?? {}), r.method == 'POST' ? 201 : 200, headers: {'content-type': 'application/json; charset=utf-8'});
  }));
}

String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Map<String, dynamic> txn(String id, DateTime date, int cents, {String name = 'Corner Shop', String? merchant}) => {
      'id': id, 'date': day(date), 'name': name, 'signed_amount_cents': cents, 'currency': 'USD',
      if (merchant != null) 'merchant': {'id': merchant, 'name': name},
    };

Map<String, dynamic> page(List<Map<String, dynamic>> items, {int? count}) => {'transactions': items, 'pagination': {'total_pages': 1, 'total_count': count ?? items.length}};

final categories = {
  'categories': [
    {'id': 'c1', 'name': 'Groceries', 'color': '#30A46C'},
    {'id': 'c2', 'name': 'Bakery', 'color': '#FF9500', 'parent': {'id': 'c1', 'name': 'Groceries'}},
    {'id': 'c3', 'name': 'Travel', 'color': '#0A84FF'},
  ],
  'pagination': {'total_pages': 1, 'total_count': 3},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Investments', () {
    final portfolio = {
      'currency': 'USD', 'value': 1000, 'cash': 0, 'gain': {'amount': 250, 'percent': 33.3}, 'day': {'amount': -5, 'percent': -0.5},
      'positions': [
        {'security_id': 's1', 'ticker': 'AMZN', 'name': 'Amazon.com Inc', 'qty': 3, 'price': 200, 'value': 600, 'weight': 60, 'avg_cost': 150, 'gain': {'amount': 150, 'percent': 33}, 'day': {'amount': -9, 'percent': -1.5}, 'accounts': [{'id': 'a1', 'name': 'Brokerage', 'qty': 3, 'value': 600}]},
        {'security_id': 's2', 'ticker': 'VOO', 'name': 'Vanguard S&P 500 ETF', 'qty': 1, 'price': 400, 'value': 400, 'weight': 40, 'avg_cost': 300, 'gain': {'amount': 100, 'percent': 33}, 'day': {'amount': 4, 'percent': 1}, 'accounts': [{'id': 'a1', 'name': 'Brokerage', 'qty': 1, 'value': 400}]},
      ],
      'accounts': [{'id': 'a1', 'name': 'Brokerage', 'value': 1000, 'weight': 100}],
      'not_counted': [{'id': 'a2', 'name': 'Unvested shares', 'value': 500}],
    };

    testWidgets('adds holdings up, warns about one big company and sorts', (tester) async {
      await tester.pumpWidget(app(InvestmentsScreen(api: FakeServer({'portfolio': portfolio}).api)));
      await tester.pumpAndSettle();
      expect(find.text(r'$1,000.00'), findsOneWidget);
      expect(find.text('Amazon.com Inc alone is 60% of this.'), findsOneWidget);
      double top(String ticker) => tester.getTopLeft(find.text(ticker).last).dy;
      expect(top('AMZN'), lessThan(top('VOO')));
      await tester.ensureVisible(find.text('Best today'));
      await tester.tap(find.text('Best today'));
      await tester.pumpAndSettle();
      expect(top('VOO'), lessThan(top('AMZN')));
      expect(find.text('Unvested shares'), findsOneWidget);
    });
  });

  group('Cash ahead', () {
    final today = DateTime.now();
    Map<String, dynamic> forecast() => {
          'today': day(today), 'balance': 1000, 'days': 90, 'currency': 'USD', 'accounts': [{'id': 'a1', 'name': 'Checking'}], 'cards_without_bill': ['Card 5489'],
          'events': [
            {'key': 'rent', 'date': day(today.add(const Duration(days: 5))), 'name': 'Rent', 'amount': -1200, 'kind': 'bill'},
            {'key': 'pay', 'date': day(today.add(const Duration(days: 9))), 'name': 'Paycheck', 'amount': 2000, 'kind': 'pattern', 'seen': 3, 'last_date': day(today.subtract(const Duration(days: 20)))},
          ],
        };

    testWidgets('leads with the lowest point, and remembers what is left out', (tester) async {
      final server = FakeServer({'cash_forecast': (_) => forecast()});
      await tester.pumpWidget(app(ForecastScreen(api: server.api)));
      await tester.pumpAndSettle();
      expect(find.text('−\$200'), findsOneWidget);
      expect(find.text('You would run short that day.'), findsOneWidget);
      expect(find.textContaining('Card 5489 isn’t either'), findsOneWidget);

      await tester.ensureVisible(find.text('Rent'));
      await tester.tap(find.text('Rent'));
      await tester.pumpAndSettle();
      expect(find.text('You would run short that day.'), findsNothing);
      expect((await SharedPreferences.getInstance()).getStringList(ForecastScreen.leftOut), ['rent']);

      await tester.pumpWidget(app(ForecastScreen(key: UniqueKey(), api: server.api)));
      await tester.pumpAndSettle();
      expect(find.text('You would run short that day.'), findsNothing);
    });
  });

  group('Sort', () {
    Map<String, dynamic> group(String name, List<String> ids) => {
          'name': name, 'type': 'expense', 'count': ids.length, 'total': 20, 'currency': 'USD', 'transaction_ids': ids,
          'latest': [{'date': '2026-12-01', 'name': '$name #12', 'amount': 20, 'account': 'Card'}],
        };
    FakeServer server() => FakeServer({
          'GET categorization': {'remaining': 3, 'frequent_category_ids': ['c1', 'gone'], 'groups': [group('Bakery Bros', ['1', '2']), group('Airline', ['3'])]},
          'POST categorization': {'updated': 2, 'rule_id': 'r1'},
          'categories': categories,
        });

    testWidgets('files a card, remembers it and can take it back', (tester) async {
      final s = server();
      await tester.pumpWidget(app(SortScreen(api: s.api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groceries'));
      await tester.pumpAndSettle();
      final body = jsonDecode(s.sent.last.split('categorization ').last) as Map;
      expect(body, {'transaction_ids': ['1', '2'], 'category_id': 'c1', 'remember': true, 'name': 'Bakery Bros', 'type': 'expense'});
      expect(find.text('Always do this for Airline'), findsOneWidget);

      await tester.ensureVisible(find.text('Undo'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Always do this for Bakery Bros'), findsOneWidget);
      expect(s.sent.last, 'DELETE categorization {"transaction_ids":["1","2"],"rule_id":"r1"}');
    });

    testWidgets('swiping leaves a card for later', (tester) async {
      await tester.pumpWidget(app(SortScreen(api: server().api)));
      await tester.pumpAndSettle();
      await tester.fling(find.text('Bakery Bros #12'), const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('Always do this for Airline'), findsOneWidget);
      await tester.ensureVisible(find.text('Later'));
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('That’s it for now'), findsOneWidget);
      await tester.tap(find.text('Go through the ones you skipped'));
      await tester.pumpAndSettle();
      expect(find.text('Always do this for Bakery Bros'), findsOneWidget);
    });

    testWidgets('a card the server refused comes back', (tester) async {
      final s = server()..refuse = true;
      await tester.pumpWidget(app(SortScreen(api: s.api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Just moved money'));
      await tester.pumpAndSettle();
      expect(find.text('Not now'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await tester.fling(find.text('Airline #12'), const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('Always do this for Bakery Bros'), findsOneWidget);
    });
  });

  group('Recap', () {
    Map<String, dynamic> recap({bool empty = false}) => {
          'month': '2026-11-01', 'finished': true, 'first_month': '2026-09-01', 'currency': 'USD',
          'income': empty ? 0 : 5000, 'spent': empty ? 0 : 3000, 'saved': empty ? 0 : 2000, 'previous_spent': 2500, 'normal_spent': 2600, 'purchases': empty ? 0 : 41,
          'categories': [{'id': 'c1', 'name': 'Groceries', 'total': 900, 'normal': 700}],
          'biggest': [{'transaction_id': 't1', 'name': 'Airline', 'amount': 600, 'date': '2026-11-14'}],
          'favorite': {'name': 'Corner Shop', 'count': 9, 'total': 120}, 'busiest_day': {'date': '2026-11-14', 'total': 700}, 'quiet_days': 6,
          'net_worth': {'values': [{'date': '2026-11-01', 'value': 100000}, {'date': '2026-11-30', 'value': 101500}]},
          'unconfirmed_transfers': 0, 'unsorted': {'count': 4, 'total': 80},
        };

    testWidgets('turns by tapping, and by itself only while it moves', (tester) async {
      final server = FakeServer({'recaps/2026-11': recap()});
      await tester.pumpWidget(app(RecapScreen(month: DateTime(2026, 11), api: server.api)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('In November you spent'), findsOneWidget);
      expect(find.text(r'$3,000'), findsOneWidget);
      expect(find.text(r'$400 more than a usual month.'), findsOneWidget);
      await tester.tapAt(const Offset(600, 400));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Most went to Groceries'), findsOneWidget);
      await tester.tapAt(const Offset(40, 400));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('In November you spent'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Most went to Groceries'), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getBool('recap_seen_2026-11'), isTrue);

      // Holding stops the clock.
      final finger = await tester.startGesture(const Offset(600, 400));
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('Most went to Groceries'), findsOneWidget);
      await finger.up();
      await tester.pump(const Duration(seconds: 1));

      for (var i = 0; i < 8; i++) {
        await tester.tapAt(const Offset(600, 400));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Sort purchases'), findsOneWidget);
    });

    testWidgets('waits to be turned with Reduce Motion on', (tester) async {
      await tester.pumpWidget(app(RecapScreen(month: DateTime(2026, 11), api: FakeServer({'recaps/2026-11': recap()}).api), still: true));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('In November you spent'), findsOneWidget);
    });

    testWidgets('says so when a month has nothing in it', (tester) async {
      await tester.pumpWidget(app(RecapScreen(month: DateTime(2026, 11), api: FakeServer({'recaps/2026-11': recap(empty: true)}).api), still: true));
      await tester.pumpAndSettle();
      expect(find.text('Nothing to tell about November'), findsOneWidget);
    });

    test('is offered early in a month, once', () async {
      expect(await unseenRecap(DateTime(2026, 12, 3)), DateTime(2026, 11));
      expect(await unseenRecap(DateTime(2026, 12, 11)), isNull);
      SharedPreferences.setMockInitialValues({'recap_seen_2026-11': true});
      expect(await unseenRecap(DateTime(2026, 12, 3)), isNull);
    });
  });

  group('History', () {
    final now = DateTime.now();
    final last = DateTime(now.year, now.month - 1, 10), before = DateTime(now.year, now.month - 2, 10);

    testWidgets('shows a year with a merchant and narrows to a month', (tester) async {
      final server = FakeServer({'transactions': page([txn('1', last, -3000), txn('2', last, -1000), txn('3', before, -2000)])});
      await tester.pumpWidget(app(HistoryScreen(title: 'Corner Shop', merchantId: 'm1', api: server.api)));
      await tester.pumpAndSettle();
      expect(server.sent.single, contains('merchant_id=m1'));
      expect(find.text(r'$60'), findsOneWidget);
      expect(find.text(r'3 transactions · usually $30 a month'), findsOneWidget);
      await tester.tapAt(tester.getCenter(find.byType(V2Columns)).translate(tester.getSize(find.byType(V2Columns)).width / 12 * 4.5, 0));
      await tester.pumpAndSettle();
      expect(find.text(r'$40'), findsOneWidget);
    });

    testWidgets('a category includes what is filed under it', (tester) async {
      final server = FakeServer({'categories': categories, 'transactions': page([txn('1', last, -3000)])});
      await tester.pumpWidget(app(HistoryScreen(title: 'Groceries', categoryId: 'c1', api: server.api)));
      await tester.pumpAndSettle();
      expect(server.sent.last, allOf(contains('category_ids[]=c1'), contains('category_ids[]=c2'), isNot(contains('category_ids[]=c3'))));
    });

    test('a merchant the bank never named is searched by the steady part', () {
      expect(historySearch('SQ *BLUE BOTTLE 0342 OAKLAND'), 'SQ *BLUE BOTTLE');
      expect(historySearch('PAYPAL *STEAM - 4029357733'), 'PAYPAL *STEAM');
      expect(historySearch('7-ELEVEN'), '7-ELEVEN');
    });
  });

  group('Filters', () {
    testWidgets('narrow the list, are named, and can be dropped one by one', (tester) async {
      final server = FakeServer({'categories': categories, 'transactions': (http.Request r) => page([txn('1', DateTime.now(), -3000)], count: r.url.queryParameters.containsKey('amount_over') ? 7 : 90)});
      await tester.pumpWidget(app(V2TransactionsScreen(api: server.api)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Money out'));
      await tester.enterText(find.byType(TextField).at(find.byType(TextField).evaluate().length - 2), '50');
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      await tester.tap(find.text('Show 7 transactions'));
      await tester.pumpAndSettle();
      expect(server.sent.where((q) => q.contains('per_page=50')).last, allOf(contains('type=expense'), contains('amount_over=50')));
      expect(find.text('7 found'), findsOneWidget);
      await tester.tap(find.text(r'Over $50'));
      await tester.pumpAndSettle();
      expect(server.sent.where((q) => q.contains('per_page=50')).last, allOf(contains('type=expense'), isNot(contains('amount_over'))));
      expect(find.text('Money out'), findsOneWidget);
    });

    test('are described in words', () {
      final parts = filterParts(TransactionFilter(moneyIn: true, over: 10, under: 25.5, start: DateTime(DateTime.now().year, 3, 1), accounts: const {'a': 'Checking'}));
      expect(parts.map((p) => p.$1), ['Money in', r'$10 to $25.50', 'Since Mar 1', 'Checking']);
      expect(parts.last.$2.accounts, isEmpty);
      expect(parts.last.$2.over, 10);
    });
  });

  group('Motion', () {
    testWidgets('a chart whose points arrive later still gets drawn', (tester) async {
      Widget at(List<SeriesPoint> points) => app(Scaffold(body: Builder(builder: (context) => Column(children: [V2LineChart(points: points), Text('${V2.accent(context).toARGB32()}')]))));
      final points = [for (var i = 0; i < 5; i++) SeriesPoint(DateTime(2026, 12, i + 1), 10.0 + i)];
      await tester.pumpWidget(at(const []));
      await tester.pumpWidget(at(points));
      await tester.pumpAndSettle();
      final picture = find.descendant(of: find.byType(V2LineChart), matching: find.byType(CustomPaint));
      final accent = Color(int.parse(tester.widget<Text>(find.byType(Text)).data!));
      // Not cut short by the drawing-in, with its line and the dot at its end.
      expect(picture, paints..path()..path(color: accent, style: PaintingStyle.stroke)..circle()..circle(color: accent));
      expect(picture, isNot(paints..clipRect()));
    });

    testWidgets('rolling digits settle into ordinary text', (tester) async {
      Widget at(String v) => app(Scaffold(body: V2RollingText(v)));
      await tester.pumpWidget(at(r'$100'));
      await tester.pumpWidget(at(r'$250'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(find.text(r'$250'), findsOneWidget);
    });

    testWidgets('tabs are built when opened, then one at a time, and stay', (tester) async {
      final built = <int>[];
      Widget at(int i) => app(V2TabStack(index: i, children: [for (var n = 0; n < 3; n++) Builder(builder: (_) {
            if (!built.contains(n)) built.add(n);
            return Text('tab $n');
          })]));
      await tester.pumpWidget(at(0));
      expect(built, [0]);
      await tester.pumpWidget(at(2));
      await tester.pumpAndSettle();
      expect(built, [0, 2]);
      expect(find.text('tab 2').hitTestable(), findsOneWidget);
      expect(find.text('tab 0').hitTestable(), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      expect(built, [0, 2, 1]);
    });

    testWidgets('what is closed is not built', (tester) async {
      Widget at(bool open) => app(Scaffold(body: V2Expand(open: open, builder: (_) => const Text('inside'))));
      await tester.pumpWidget(at(false));
      expect(find.text('inside'), findsNothing);
      await tester.pumpWidget(at(true));
      await tester.pumpAndSettle();
      expect(find.text('inside'), findsOneWidget);
      await tester.pumpWidget(at(false));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('inside'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('inside'), findsNothing);
    });
  });
}
