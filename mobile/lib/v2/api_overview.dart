part of 'api.dart';

/// Which transactions to list. The defaults ask for all of them.
class TransactionFilter {
  const TransactionFilter({this.accounts = const {}, this.categories = const {}, this.moneyIn, this.over, this.under, this.start, this.end});

  /// Ids, with the names to show for them.
  final Map<String, String> accounts;
  final Map<String, String> categories;

  /// True for money in, false for money out, null for both.
  final bool? moneyIn;
  final double? over;
  final double? under;
  final DateTime? start;
  final DateTime? end;

  bool get isEmpty => accounts.isEmpty && categories.isEmpty && moneyIn == null && over == null && under == null && start == null && end == null;

  TransactionFilter get withoutDates => TransactionFilter(accounts: accounts, categories: categories, moneyIn: moneyIn, over: over, under: under);

  Map<String, dynamic> get query => {
        if (accounts.isNotEmpty) 'account_ids[]': accounts.keys.toList(),
        if (categories.isNotEmpty) 'category_ids[]': categories.keys.toList(),
        if (moneyIn != null) 'type': moneyIn! ? 'income' : 'expense',
        if (over != null) 'amount_over': over,
        if (under != null) 'amount_under': under,
      };
}

/// A change in dollars, and in percent when there was something to start from.
class Change {
  const Change(this.amount, this.percent);
  final double amount;
  final double? percent;

  static Change? of(dynamic j) => j is Map ? Change(_num(j['amount']) ?? 0, _num(j['percent'])) : null;
}

/// One security added up across accounts.
class Position {
  const Position({required this.id, required this.ticker, required this.name, required this.qty, required this.value, required this.weight, this.price, this.avgCost, this.gain, this.day, this.costIncomplete = false, this.accounts = const []});
  final String id;
  final String ticker;
  final String name;
  final double qty;
  final double value;

  /// Percent of everything invested.
  final double weight;
  final double? price;
  final double? avgCost;
  final Change? gain;
  final Change? day;

  /// Some shares have no known cost, so [gain] leaves them out.
  final bool costIncomplete;
  final List<({String id, String name, double qty, double value})> accounts;

  factory Position.fromJson(Map<String, dynamic> j) => Position(
        id: j['security_id'].toString(),
        ticker: j['ticker']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        qty: _num(j['qty']) ?? 0,
        value: _num(j['value']) ?? 0,
        weight: _num(j['weight']) ?? 0,
        price: _num(j['price']),
        avgCost: _num(j['avg_cost']),
        gain: Change.of(j['gain']),
        day: Change.of(j['day']),
        costIncomplete: j['cost_incomplete'] == true,
        accounts: AuditorApi._list(j['accounts']).map((a) => (id: a['id'].toString(), name: a['name']?.toString() ?? '', qty: _num(a['qty']) ?? 0, value: _num(a['value']) ?? 0)).toList(),
      );
}

class Portfolio {
  const Portfolio({required this.value, required this.positions, this.currency = 'USD', this.cash = 0, this.gain, this.day, this.accounts = const [], this.notCounted = const []});
  final double value;
  final double cash;
  final String currency;
  final Change? gain;
  final Change? day;
  final List<Position> positions;
  final List<({String id, String name, double value, double weight})> accounts;

  /// Invested accounts left out of the total, such as unvested shares.
  final List<({String id, String name, double value})> notCounted;

  factory Portfolio.fromJson(Map<String, dynamic> j) => Portfolio(
        value: _num(j['value']) ?? 0,
        cash: _num(j['cash']) ?? 0,
        currency: j['currency']?.toString() ?? 'USD',
        gain: Change.of(j['gain']),
        day: Change.of(j['day']),
        positions: AuditorApi._list(j['positions']).map(Position.fromJson).toList(),
        accounts: AuditorApi._list(j['accounts']).map((a) => (id: a['id'].toString(), name: a['name']?.toString() ?? '', value: _num(a['value']) ?? 0, weight: _num(a['weight']) ?? 0)).toList(),
        notCounted: AuditorApi._list(j['not_counted']).map((a) => (id: a['id'].toString(), name: a['name']?.toString() ?? '', value: _num(a['value']) ?? 0)).toList(),
      );
}

/// Money expected in ([amount] above zero) or out of the cash accounts.
class ForecastEvent {
  const ForecastEvent({required this.key, required this.date, required this.name, required this.amount, required this.kind, this.logoUrl, this.seen, this.lastDate});

  /// The same for every repeat of one thing.
  final String key;
  final DateTime date;
  final String name;
  final double amount;

  /// card, bill, or pattern: noticed because it has been repeating.
  final String kind;
  final String? logoUrl;
  final int? seen;
  final DateTime? lastDate;

  factory ForecastEvent.fromJson(Map<String, dynamic> j) => ForecastEvent(
        key: j['key'].toString(),
        date: DateTime.parse(j['date'].toString()),
        name: j['name']?.toString() ?? '',
        amount: _num(j['amount']) ?? 0,
        kind: j['kind']?.toString() ?? '',
        logoUrl: j['logo_url']?.toString(),
        seen: _num(j['seen'])?.toInt(),
        lastDate: DateTime.tryParse(j['last_date']?.toString() ?? ''),
      );
}

class CashForecast {
  const CashForecast({required this.today, required this.balance, required this.days, required this.events, this.currency = 'USD', this.accounts = const [], this.cardsWithoutBill = const []});
  final DateTime today;
  final double balance;
  final int days;
  final String currency;
  final List<ForecastEvent> events;
  final List<String> accounts;

  /// Cards that owe money but whose bank doesn't share the bill.
  final List<String> cardsWithoutBill;

  factory CashForecast.fromJson(Map<String, dynamic> j) => CashForecast(
        today: DateTime.parse(j['today'].toString()),
        balance: _num(j['balance']) ?? 0,
        days: _num(j['days'])?.toInt() ?? 0,
        currency: j['currency']?.toString() ?? 'USD',
        events: AuditorApi._list(j['events']).map(ForecastEvent.fromJson).toList(),
        accounts: AuditorApi._list(j['accounts']).map((a) => a['name'].toString()).toList(),
        cardsWithoutBill: ((j['cards_without_bill'] as List?) ?? const []).map((c) => c.toString()).toList(),
      );

  /// The balance at the end of each of the next [length] days, today first,
  /// without the events whose keys are in [without].
  List<SeriesPoint> balances(int length, Set<String> without) {
    var running = balance;
    return [
      for (var i = 0; i <= length; i++)
        () {
          final day = DateTime(today.year, today.month, today.day + i);
          for (final e in events) {
            if (!without.contains(e.key) && e.date.year == day.year && e.date.month == day.month && e.date.day == day.day) running += e.amount;
          }
          return SeriesPoint(day, running);
        }(),
    ];
  }
}

typedef RecapPurchase = ({String id, String name, String? logoUrl, double amount, DateTime date});

/// A month as a short story.
class Recap {
  const Recap({required this.month, required this.finished, required this.firstMonth, required this.income, required this.spent, required this.saved, required this.previousSpent, required this.purchases, required this.categories, required this.biggest, this.currency = 'USD', this.normalSpent, this.favorite, this.busiestDay, this.quietDays = 0, this.netWorth = const [], this.unconfirmedTransfers = 0, this.unsorted = 0, this.unsortedTotal = 0});
  final DateTime month;
  final bool finished;
  final DateTime firstMonth;
  final String currency;
  final double income;
  final double spent;
  final double saved;

  /// The month before, up to the same day when this one isn't over.
  final double previousSpent;
  final double? normalSpent;
  final int purchases;
  final List<SpendingRow> categories;
  final List<RecapPurchase> biggest;
  final ({String name, String? logoUrl, int count, double total})? favorite;
  final ({DateTime date, double total})? busiestDay;
  final int quietDays;
  final List<SeriesPoint> netWorth;
  final int unconfirmedTransfers;
  final int unsorted;
  final double unsortedTotal;

  factory Recap.fromJson(Map<String, dynamic> j) {
    final favorite = j['favorite'] as Map?, busiest = j['busiest_day'] as Map?, unsorted = j['unsorted'] as Map?;
    return Recap(
      month: DateTime.parse(j['month'].toString()),
      finished: j['finished'] == true,
      firstMonth: DateTime.tryParse(j['first_month']?.toString() ?? '') ?? DateTime.parse(j['month'].toString()),
      currency: j['currency']?.toString() ?? 'USD',
      income: _num(j['income']) ?? 0,
      spent: _num(j['spent']) ?? 0,
      saved: _num(j['saved']) ?? 0,
      previousSpent: _num(j['previous_spent']) ?? 0,
      normalSpent: _num(j['normal_spent']),
      purchases: _num(j['purchases'])?.toInt() ?? 0,
      categories: AuditorApi._list(j['categories']).map(SpendingRow.fromJson).toList(),
      biggest: AuditorApi._list(j['biggest'])
          .map((b) => (id: b['transaction_id'].toString(), name: b['name']?.toString() ?? '', logoUrl: b['logo_url']?.toString(), amount: _num(b['amount']) ?? 0, date: DateTime.parse(b['date'].toString())))
          .toList(),
      favorite: favorite == null ? null : (name: favorite['name'].toString(), logoUrl: favorite['logo_url']?.toString(), count: (favorite['count'] as num).toInt(), total: _num(favorite['total']) ?? 0),
      busiestDay: busiest == null ? null : (date: DateTime.parse(busiest['date'].toString()), total: _num(busiest['total']) ?? 0),
      quietDays: _num(j['quiet_days'])?.toInt() ?? 0,
      netWorth: AuditorApi._list((j['net_worth'] as Map?)?['values']).map((v) => SeriesPoint(DateTime.parse(v['date'].toString()), _num(v['value']) ?? 0)).toList(),
      unconfirmedTransfers: _num(j['unconfirmed_transfers'])?.toInt() ?? 0,
      unsorted: _num(unsorted?['count'])?.toInt() ?? 0,
      unsortedTotal: _num(unsorted?['total']) ?? 0,
    );
  }
}

/// Uncategorized transactions that belong together.
class SortGroup {
  const SortGroup({required this.name, required this.income, required this.count, required this.total, required this.ids, required this.latest, this.logoUrl, this.currency = 'USD'});
  final String name;
  final bool income;
  final int count;
  final double total;
  final String? logoUrl;
  final String currency;
  final List<String> ids;
  final List<({DateTime date, String name, double amount, String account})> latest;

  factory SortGroup.fromJson(Map<String, dynamic> j) => SortGroup(
        name: j['name']?.toString() ?? '',
        income: j['type'] == 'income',
        count: _num(j['count'])?.toInt() ?? 0,
        total: _num(j['total']) ?? 0,
        logoUrl: j['logo_url']?.toString(),
        currency: j['currency']?.toString() ?? 'USD',
        ids: ((j['transaction_ids'] as List?) ?? const []).map((i) => i.toString()).toList(),
        latest: AuditorApi._list(j['latest']).map((t) => (date: DateTime.parse(t['date'].toString()), name: t['name']?.toString() ?? '', amount: _num(t['amount']) ?? 0, account: t['account']?.toString() ?? '')).toList(),
      );
}

extension OverviewApi on AuditorApi {
  Future<Portfolio> portfolio() async => Portfolio.fromJson(await _get('/api/v1/portfolio'));

  /// A security's daily closing prices from [since], oldest first.
  Future<List<SeriesPoint>> prices(String securityId, DateTime since) async {
    final points = <SeriesPoint>[];
    for (var page = 1; page <= 10; page++) {
      final body = await _get('/api/v1/security_prices', {'security_id': securityId, 'start_date': AuditorApi._d(since), 'per_page': 100, 'page': page});
      for (final p in AuditorApi._list(body['security_prices'])) {
        final date = DateTime.tryParse(p['date']?.toString() ?? ''), price = _num(p['price_amount']);
        if (date != null && price != null) points.add(SeriesPoint(date, price));
      }
      if (page >= AuditorApi._pages(body)) break;
    }
    return points..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<CashForecast> cashForecast({int days = 90}) async => CashForecast.fromJson(await _get('/api/v1/cash_forecast', {'days': days}));

  Future<Recap> recap(DateTime month) async => Recap.fromJson(await _get('/api/v1/recaps/${month.year}-${month.month.toString().padLeft(2, '0')}'));

  Future<({int remaining, List<String> frequent, List<SortGroup> groups})> sortQueue() async {
    final body = await _get('/api/v1/categorization');
    return (
      remaining: _num(body['remaining'])?.toInt() ?? 0,
      frequent: ((body['frequent_category_ids'] as List?) ?? const []).map((i) => i.toString()).toList(),
      groups: AuditorApi._list(body['groups']).map(SortGroup.fromJson).toList(),
    );
  }

  /// Files a group under [categoryId], or as money that only moved between
  /// your accounts when that is null. [remember] makes a rule for the next
  /// ones; its id comes back, for [unsort].
  Future<String?> sort(SortGroup group, {String? categoryId, required bool remember}) async => (await _send('POST', '/api/v1/categorization', {
        'transaction_ids': group.ids,
        if (categoryId == null) 'moved': true else 'category_id': categoryId,
        'remember': remember,
        'name': group.name,
        'type': group.income ? 'income' : 'expense',
      }))['rule_id']
          ?.toString();

  Future<void> unsort(SortGroup group, {String? ruleId}) => _send('DELETE', '/api/v1/categorization', {'transaction_ids': group.ids, if (ruleId != null) 'rule_id': ruleId});

  /// Everything matching since [since], newest first, up to a thousand.
  Future<List<FeedTransaction>> allTransactions({required DateTime since, String? merchantId, String? search, TransactionFilter filter = const TransactionFilter()}) async {
    final all = <FeedTransaction>[];
    for (var page = 1; page <= 10; page++) {
      final reply = await transactions(startDate: since, merchantId: merchantId, search: search, filter: filter, page: page, perPage: 100);
      all.addAll(reply.items);
      if (page >= reply.totalPages) break;
    }
    return all;
  }
}
