import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/v2/api.dart';

void main() {
  test('parses a transaction with merchant logo, category, account and pending', () {
    final t = FeedTransaction.fromJson({
      'id': '1', 'date': '2026-12-10', 'name': 'WHOLEFDS #10234', 'signed_amount_cents': -8642, 'currency': 'USD', 'pending': true,
      'account': {'id': 'a', 'name': 'Card'}, 'category': {'id': 'c', 'name': 'Groceries', 'color': '#30a46c'},
      'merchant': {'id': 'm', 'name': 'Whole Foods Market', 'logo_url': 'https://logo/wf.png'},
    });
    expect(t.amount, -86.42);
    expect(t.displayName, 'Whole Foods Market');
    expect(t.merchantLogoUrl, 'https://logo/wf.png');
    expect(t.pending, isTrue);
    expect(t.accountName, 'Card');
  });

  test('holdings use today, fall back to the latest date, and compute gain from average cost', () async {
    final requests = <Uri>[];
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      requests.add(r.url);
      if (r.url.queryParameters.containsKey('date')) return http.Response(jsonEncode({'holdings': []}), 200);
      return http.Response(jsonEncode({'holdings': [
        {'date': '2026-12-09', 'qty': '10', 'price': r'$90.00', 'amount': r'$900.00', 'avg_cost': r'$100.00', 'security': {'ticker': 'OLD'}},
        {'date': '2026-12-10', 'qty': '10', 'price': r'$95.00', 'amount': r'$950.00', 'avg_cost': r'$100.00', 'security': {'ticker': 'AAPL', 'name': 'Apple'}},
      ]}), 200);
    }));

    final holdings = await api.holdings('acc');

    expect(requests.first.queryParameters['date'], isNotNull);
    expect(holdings.single.ticker, 'AAPL');
    expect(holdings.single.gain, -50);
    expect(holdings.single.gainPercent, closeTo(-5, 0.001));
  });

  test('net worth series reads the period values', () async {
    final api = AuditorApi(token: 't', client: MockClient((r) async {
      expect(r.url.queryParameters['period'], 'last_30_days');
      return http.Response(jsonEncode({'net_worth_series': {'values': [{'date': '2026-11-11', 'value': 100}, {'date': '2026-12-11', 'value': 110.5}]}}), 200);
    }));
    final s = await api.netWorthSeries('last_30_days');
    expect(s.map((p) => p.value), [100, 110.5]);
  });
}
