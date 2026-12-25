import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sure_mobile/v2/api.dart';
import 'package:sure_mobile/v2/future_screen.dart';
import 'package:sure_mobile/v2/safe_to_spend.dart';
import 'package:sure_mobile/v2/ui.dart';

import 'overview_test.dart' show FakeServer, app, day;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final today = DateTime(2026, 12, 24);
  Map<String, dynamic> event(String key, int inDays, num amount, {String kind = 'bill'}) =>
      {'key': key, 'date': day(DateTime(2026, 12, 24 + inDays)), 'name': key, 'amount': amount, 'kind': kind};
  Map<String, dynamic> cash(List<Map<String, dynamic>> events) =>
      {'currency': 'USD', 'today': day(today), 'days': 30, 'balance': 5000, 'accounts': [{'id': 'a1', 'name': 'Checking'}], 'events': events, 'cards_without_bill': []};

  group('SafeToSpend', () {
    SafeToSpend of(List<Map<String, dynamic>> events, {double cards = 0, double cushion = 0, Set<String> without = const {}}) =>
        SafeToSpend.of(CashForecast.fromJson(cash(events)), cards: cards, cushion: cushion, without: without);

    test('is measured where cash is lowest, not at the end', () {
      final s = of([event('Rent', 3, -2000), event('Pay', 10, 6000, kind: 'pattern')]);
      expect(s.amount, 3000);
      expect(s.lowDay, DateTime(2026, 12, 27));
      expect(s.moneyIn, 0);
      expect(s.perDay, 100);
    });

    test('counts a paycheck that lands before the bill, and on its day', () {
      expect(of([event('Pay', 2, 1000, kind: 'pattern'), event('Rent', 3, -2000)]).amount, 4000);
      expect(of([event('Rent', 3, -2000), event('Pay', 3, 1000, kind: 'pattern')]).amount, 4000);
    });

    test('takes all the cards owe once, plus the cushion', () {
      expect(of([event('Card', 5, -400, kind: 'card')], cards: 900, cushion: 1000).amount, 3100);
    });

    test('money coming in never adds to what is safe today', () => expect(of([event('Pay', 5, 6000, kind: 'pattern')]).amount, 5000));

    test('skips what was left out in Cash ahead', () => expect(of([event('Rent', 3, -2000)], without: {'Rent'}).amount, 5000));
  });

  group('FuturePlan', () {
    test('grows at the yearly rate and adds savings', () {
      expect(const FuturePlan(monthly: 0, growth: 5, stopIn: 45).run(1000)[1], closeTo(1050, 0.01));
      expect(const FuturePlan(monthly: 100, growth: 0, stopIn: 45).run(1000)[2], 3400);
    });

    test('living costs start when work stops, and it says when the money is gone', () {
      const plan = FuturePlan(monthly: 0, growth: 0, stopIn: 2, spending: 1200);
      expect(plan.run(3600)[2], 3600);
      expect(plan.run(3600)[3], closeTo(2400, 0.01));
      expect(plan.emptyIn(3600), 5);
      expect(const FuturePlan(monthly: 0, growth: 5, stopIn: 0, spending: 30000).emptyIn(1000000), isNull);
    });

    test('the soonest stop lasts, and one year sooner does not', () {
      const plan = FuturePlan(monthly: 2000, growth: 4, spending: 60000);
      final soonest = plan.earliestStop(200000)!;
      expect(plan.copyWith(stopIn: soonest).emptyIn(200000), isNull);
      expect(plan.copyWith(stopIn: soonest - 1).emptyIn(200000), isNotNull);
      expect(const FuturePlan(monthly: 0, growth: 0).earliestStop(1000), isNull);
    });

    test('a crash and a big moment land in their year', () {
      expect(const FuturePlan(monthly: 0, growth: 0, stopIn: 45, crash: true).run(1000)[1], closeTo(700, 0.01));
      expect(const FuturePlan(monthly: 0, growth: 0, stopIn: 45, events: [(name: 'House', amount: -400, years: 3)]).run(1000).sublist(2, 4), [1000, 600]);
    });

    test('comes back the same after saving', () {
      const plan = FuturePlan(monthly: 1, growth: 2.5, stopIn: 3, spending: 4, crash: true, events: [(name: 'House', amount: -400, years: 3)]);
      expect(FuturePlan.fromJson(plan.toJson()).toJson(), plan.toJson());
    });
  });

  testWidgets('Safe to spend shows the sum and keeps the cushion', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    addTearDown(tester.view.reset);
    final server = FakeServer({'cash_forecast': cash([event('Rent', 3, -2000), event('Pay', 10, 6000, kind: 'pattern')])});
    await tester.pumpWidget(app(SafeToSpendScreen(api: server.api, cards: 500)));
    await tester.pumpAndSettle();
    expect(server.sent.single, contains('days=30'));
    expect(find.text('You can spend'), findsOneWidget);
    expect(find.textContaining(r'$50 a day for the next 30 days'), findsOneWidget);

    tester.widget<Slider>(find.byType(Slider)).onChanged!(4000);
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(4000);
    await tester.pumpAndSettle();
    expect(find.text('You’re short by'), findsOneWidget);
    expect(await SafeToSpend.savedCushion(), 4000);
  });

  testWidgets('Your future answers, takes a big moment and remembers it', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    final server = FakeServer({'portfolio': {'currency': 'USD', 'value': 1000000, 'cash': 0, 'positions': []}});
    await tester.pumpWidget(app(FutureScreen(api: server.api)));
    await tester.pumpAndSettle();
    expect(find.text('The money lasts'), findsOneWidget);
    expect(find.byType(V2LineChart), findsOneWidget);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'House');
    await tester.enterText(find.byType(TextField).last, '900,000');
    await tester.pump();
    await tester.tap(find.text('Add to the plan'));
    await tester.pumpAndSettle();
    expect(find.text('House'), findsOneWidget);
    expect(find.textContaining('It runs out in'), findsOneWidget);

    await tester.pumpWidget(app(FutureScreen(key: UniqueKey(), api: server.api)));
    await tester.pumpAndSettle();
    expect(find.text('House'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove House'));
    await tester.pumpAndSettle();
    expect(find.text('The money lasts'), findsOneWidget);
  });
}
