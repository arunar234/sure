import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../services/api_config.dart';

part 'api_overview.dart';

/// Data for the redesigned screens, read straight from the server API.
/// (The older screens keep their offline-first providers; these screens show
/// live data and fall back to an error/retry state when the server is away.)

class FeedTransaction {
  const FeedTransaction({
    required this.id,
    required this.date,
    required this.name,
    required this.signedCents,
    required this.currency,
    this.accountId,
    this.accountName,
    this.categoryId,
    this.categoryName,
    this.categoryColor,
    this.merchantName,
    this.merchantLogoUrl,
    this.notes,
    this.pending = false,
    this.excluded = false,
    this.kind,
    this.transferId,
    this.transferStatus,
    this.transferOtherAccount,
    this.tags = const [],
    this.splitParent = false,
    this.splitChild = false,
    this.raw = const {},
  });

  final String id;
  final DateTime date;
  final String name;

  /// Positive = money in, negative = money out.
  final int signedCents;
  final String currency;
  final String? accountId;
  final String? accountName;
  final String? categoryId;
  final String? categoryName;
  final String? categoryColor;
  final String? merchantName;
  final String? merchantLogoUrl;
  final String? notes;
  final bool pending;
  final bool excluded;
  final String? kind;

  /// Set when this is one leg of a transfer between your own accounts.
  final String? transferId;
  final String? transferStatus;
  final String? transferOtherAccount;
  final List<TagOption> tags;

  /// Divided into parts; the parts carry the amount and the categories.
  final bool splitParent;

  /// One part of a split; changed in the split editor.
  final bool splitChild;
  final Map<String, dynamic> raw;

  bool get isConfirmedTransfer => transferId != null && transferStatus == 'confirmed';
  bool get isTransferLike => isConfirmedTransfer || kind == 'funds_movement' || (kind?.contains('transfer') ?? false) || kind == 'cc_payment' || kind == 'loan_payment' || kind == 'investment_contribution';

  double get amount => signedCents / 100;
  String? get merchantId => (raw['merchant'] as Map?)?['id']?.toString();
  String get displayName => (merchantName?.isNotEmpty ?? false) ? merchantName! : name;

  factory FeedTransaction.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic>? m(String k) => (j[k] is Map) ? (j[k] as Map).cast<String, dynamic>() : null;
    final category = m('category');
    final merchant = m('merchant');
    final account = m('account');
    final transfer = m('transfer');
    return FeedTransaction(
      id: j['id'].toString(),
      date: DateTime.tryParse(j['date']?.toString() ?? '') ?? DateTime.now(),
      name: j['name']?.toString() ?? '',
      signedCents: (j['signed_amount_cents'] as num?)?.toInt() ?? 0,
      currency: j['currency']?.toString() ?? 'USD',
      accountId: account?['id']?.toString(),
      accountName: account?['name']?.toString(),
      categoryId: category?['id']?.toString(),
      categoryName: category?['name']?.toString(),
      categoryColor: category?['color']?.toString(),
      merchantName: merchant?['name']?.toString(),
      merchantLogoUrl: merchant?['logo_url']?.toString(),
      notes: j['notes']?.toString(),
      pending: j['pending'] == true,
      excluded: j['excluded'] == true,
      kind: j['kind']?.toString(),
      transferId: transfer?['id']?.toString(),
      transferStatus: transfer?['status']?.toString(),
      transferOtherAccount: (transfer?['other_account'] as Map?)?['name']?.toString(),
      tags: ((j['tags'] as List?) ?? const []).whereType<Map>().map((t) => TagOption.fromJson(t.cast<String, dynamic>())).toList(),
      splitParent: j['split_parent'] == true,
      splitChild: j['split_child'] == true,
      raw: j,
    );
  }
}

class TagOption {
  const TagOption({required this.id, required this.name, this.color});
  final String id;
  final String name;
  final String? color;

  factory TagOption.fromJson(Map<String, dynamic> j) => TagOption(id: j['id'].toString(), name: j['name']?.toString() ?? '', color: j['color']?.toString());
}

/// Something that repeats: a bill or subscription the server detected
/// ([suggested]) or that you track.
class RecurringBill {
  const RecurringBill({
    required this.id,
    required this.name,
    required this.amount,
    required this.currency,
    required this.nextDate,
    required this.status,
    this.lastDate,
    this.logoUrl,
    this.accountName,
    this.occurrences = 0,
    this.manual = false,
  });

  final String id;
  final String name;

  /// Positive = money out.
  final double amount;
  final String currency;
  final DateTime nextDate;
  final DateTime? lastDate;
  final String status;
  final String? logoUrl;
  final String? accountName;
  final int occurrences;
  final bool manual;

  bool get suggested => status == 'suggested';
  bool get active => status == 'active';

  factory RecurringBill.fromJson(Map<String, dynamic> j) {
    final merchant = (j['merchant'] as Map?)?.cast<String, dynamic>();
    return RecurringBill(
      id: j['id'].toString(),
      name: (merchant?['name'] ?? j['name'] ?? '').toString(),
      amount: ((j['expected_amount_avg_cents'] ?? j['amount_cents']) as num? ?? 0) / 100,
      currency: j['currency']?.toString() ?? 'USD',
      nextDate: DateTime.tryParse(j['next_expected_date']?.toString() ?? '') ?? DateTime.now(),
      lastDate: DateTime.tryParse(j['last_occurrence_date']?.toString() ?? ''),
      status: j['status']?.toString() ?? 'active',
      logoUrl: merchant?['logo_url']?.toString(),
      accountName: (j['account'] as Map?)?['name']?.toString(),
      occurrences: (j['occurrence_count'] as num?)?.toInt() ?? 0,
      manual: j['manual'] == true,
    );
  }
}

/// One category's spending this period against what's usual for it.
class SpendingRow {
  const SpendingRow({required this.name, required this.total, this.id, this.normal, this.color, this.children = const []});

  /// Null for spending without a category.
  final String? id;
  final String name;
  final double total;
  final double? normal;
  final String? color;
  final List<SpendingRow> children;

  double? get change => normal == null ? null : total - normal!;

  factory SpendingRow.fromJson(Map<String, dynamic> j) => SpendingRow(
        id: j['id']?.toString(),
        name: j['name']?.toString() ?? '',
        total: double.tryParse(j['total']?.toString() ?? '') ?? 0,
        normal: double.tryParse(j['normal']?.toString() ?? ''),
        color: j['color']?.toString(),
        children: ((j['subcategories'] as List?) ?? const []).whereType<Map>().map((c) => SpendingRow.fromJson(c.cast<String, dynamic>())).toList(),
      );
}

class SpendingComparison {
  const SpendingComparison({required this.total, required this.rows, required this.start, required this.end, this.normal, this.comparable = false, this.baselineStart});
  final double total;
  final double? normal;

  /// Enough history to say what's usual.
  final bool comparable;
  final DateTime start;
  final DateTime end;
  final DateTime? baselineStart;
  final List<SpendingRow> rows;

  factory SpendingComparison.fromJson(Map<String, dynamic> j) {
    DateTime? d(String k, String f) => DateTime.tryParse((j[k] as Map?)?[f]?.toString() ?? '');
    return SpendingComparison(
      total: double.tryParse(j['total']?.toString() ?? '') ?? 0,
      normal: double.tryParse(j['normal_total']?.toString() ?? ''),
      comparable: j['comparable'] == true,
      start: d('period', 'start_date') ?? DateTime.now(),
      end: d('period', 'end_date') ?? DateTime.now(),
      baselineStart: d('baseline_period', 'start_date'),
      rows: ((j['categories'] as List?) ?? const []).whereType<Map>().map((c) => SpendingRow.fromJson(c.cast<String, dynamic>())).toList(),
    );
  }
}

/// One part of a split transaction. [amount] is positive.
class SplitPart {
  const SplitPart({required this.name, required this.amount, this.categoryId, this.categoryName});
  final String name;
  final double amount;
  final String? categoryId;
  final String? categoryName;
}

/// Something the server noticed: a big charge, a bill due, a broken connection.
class AlertItem {
  const AlertItem({required this.id, required this.kind, required this.title, required this.body, required this.createdAt, this.read = false, this.data = const {}});
  final String id;
  final String kind;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool read;

  /// transaction_id, account_id or destination: what to open.
  final Map<String, String> data;

  factory AlertItem.fromJson(Map<String, dynamic> j) => AlertItem(
        id: j['id'].toString(),
        kind: j['kind']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        body: j['body']?.toString() ?? '',
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
        read: j['read_at'] != null,
        data: {for (final e in ((j['data'] as Map?) ?? const {}).entries) if (e.value != null) e.key.toString(): e.value.toString()},
      );
}

class AlertInbox {
  const AlertInbox({required this.alerts, required this.unread, required this.settings, this.pushReady = false, this.pushRegistered = false});
  final List<AlertItem> alerts;
  final int unread;

  /// Which kinds are on, and large_charge_over / low_balance_under in dollars.
  final Map<String, dynamic> settings;

  /// The server has the Apple key it needs to send notifications.
  final bool pushReady;
  final bool pushRegistered;

  factory AlertInbox.fromJson(Map<String, dynamic> j) => AlertInbox(
        alerts: AuditorApi._list(j['alerts']).map(AlertItem.fromJson).toList(),
        unread: (j['unread'] as num?)?.toInt() ?? 0,
        settings: ((j['settings'] as Map?) ?? const {}).cast<String, dynamic>(),
        pushReady: j['push_ready'] == true,
        pushRegistered: j['push_registered'] == true,
      );
}

/// Part of a goal's money: an account, and how much of it counts (null = all).
class GoalAccount {
  const GoalAccount({required this.id, required this.name, this.balance, this.allocated});
  final String id;
  final String name;
  final double? balance;
  final double? allocated;
}

class Goal {
  const Goal({required this.id, required this.name, required this.target, required this.saved, required this.percent, required this.state, required this.status, this.currency = 'USD', this.color, this.notes, this.targetDate, this.monthlyNeeded, this.monthlyPace = 0, this.accounts = const []});
  final String id;
  final String name;
  final double target;
  final double saved;
  final int percent;

  /// active, paused, completed or archived.
  final String state;

  /// What the server makes of the pace: on_track, behind, reached…
  final String status;
  final String currency;
  final String? color;
  final String? notes;
  final DateTime? targetDate;
  final double? monthlyNeeded;
  final double monthlyPace;
  final List<GoalAccount> accounts;

  double get remaining => target > saved ? target - saved : 0;
  bool get completed => state == 'completed';
  bool get paused => state == 'paused';

  factory Goal.fromJson(Map<String, dynamic> j) => Goal(
        id: j['id'].toString(),
        name: j['name']?.toString() ?? '',
        target: _num(j['target_amount']) ?? 0,
        saved: _num(j['saved']) ?? 0,
        percent: _num(j['percent'])?.round() ?? 0,
        state: j['state']?.toString() ?? 'active',
        status: j['status']?.toString() ?? '',
        currency: j['currency']?.toString() ?? 'USD',
        color: j['color']?.toString(),
        notes: j['notes']?.toString(),
        targetDate: DateTime.tryParse(j['target_date']?.toString() ?? ''),
        monthlyNeeded: _num(j['monthly_needed']),
        monthlyPace: _num(j['monthly_pace']) ?? 0,
        accounts: AuditorApi._list(j['accounts']).map((a) => GoalAccount(id: a['id'].toString(), name: a['name']?.toString() ?? '', allocated: _num(a['allocated']))).toList(),
      );
}

double? _num(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

/// Shares that became, or will become, yours.
class StockVest {
  const StockVest({required this.id, required this.symbol, required this.date, required this.shares, required this.source, this.value, this.price, this.taxWithheld});
  final String id;
  final String symbol;
  final DateTime date;
  final double shares;

  /// detected (from your brokerage), projected (from the pattern) or manual.
  final String source;

  /// Worth on the day, once vested.
  final double? value;
  final double? price;
  final double? taxWithheld;

  factory StockVest.fromJson(Map<String, dynamic> j) => StockVest(
        id: j['id'].toString(),
        symbol: j['symbol']?.toString() ?? '',
        date: DateTime.tryParse(j['vests_on']?.toString() ?? '') ?? DateTime.now(),
        shares: _num(j['shares']) ?? 0,
        source: j['source']?.toString() ?? 'manual',
        value: _num(j['value']),
        price: _num(j['price']),
        taxWithheld: _num(j['tax_withheld']),
      );
}

class StockGrant {
  const StockGrant({required this.symbol, required this.vests, this.price, this.priceDate, this.withholding = 0, this.withholdingKnown = false, this.unvested, this.canProject = false});
  final String symbol;
  final List<StockVest> vests;
  final double? price;
  final DateTime? priceDate;

  /// The share of a vest held back for tax, from your last one when known.
  final double withholding;
  final bool withholdingKnown;
  final double? unvested;
  final bool canProject;

  factory StockGrant.fromJson(Map<String, dynamic> j) => StockGrant(
        symbol: j['symbol']?.toString() ?? '',
        vests: AuditorApi._list(j['vests']).map(StockVest.fromJson).toList(),
        price: _num(j['price']),
        priceDate: DateTime.tryParse(j['price_date']?.toString() ?? ''),
        withholding: _num(j['withholding_rate']) ?? 0,
        withholdingKnown: j['withholding_known'] == true,
        unvested: _num(j['unvested_shares']),
        canProject: j['can_project'] == true,
      );
}

class VestingPlan {
  const VestingPlan({required this.today, required this.grants});
  final DateTime today;
  final List<StockGrant> grants;

  factory VestingPlan.fromJson(Map<String, dynamic> j) => VestingPlan(
        today: DateTime.tryParse(j['today']?.toString() ?? '') ?? DateTime.now(),
        grants: AuditorApi._list(j['grants']).map(StockGrant.fromJson).toList(),
      );
}

/// A calendar year's numbers for a tax return.
class TaxYearSummary {
  const TaxYearSummary(this._j);
  final Map<String, dynamic> _j;

  Map<String, dynamic> _m(String k) => (_j[k] as Map?)?.cast<String, dynamic>() ?? const {};
  int get year => (_j['year'] as num).toInt();
  List<({String id, String name, bool included})> get accounts =>
      AuditorApi._list(_j['accounts']).map((a) => (id: a['id'].toString(), name: a['name']?.toString() ?? '', included: a['included'] == true)).toList();
  int get sales => _num(_m('sales')['count'])?.toInt() ?? 0;
  double get proceeds => _num(_m('sales')['proceeds']) ?? 0;
  double get knownGain => _num(_m('sales')['known_gain']) ?? 0;

  /// Sales whose purchase price the bank never gave.
  int get unknownSales => _num(_m('sales')['unknown_count'])?.toInt() ?? 0;
  double get unknownProceeds => _num(_m('sales')['unknown_proceeds']) ?? 0;
  double get dividends => _num(_m('dividends')['total']) ?? 0;
  double get interest => _num(_m('interest')['total']) ?? 0;
  double get withheld => _num(_m('withheld')['total']) ?? 0;
  int get vests => _num(_m('vests')['count'])?.toInt() ?? 0;
  double get vestValue => _num(_m('vests')['value']) ?? 0;
  double get vestTax => _num(_m('vests')['tax_withheld']) ?? 0;
  double get tagged => _num(_m('tagged')['total']) ?? 0;
  int get taggedCount => _num(_m('tagged')['count'])?.toInt() ?? 0;
  List<({String name, double amount})> get spending =>
      AuditorApi._list(_j['spending']).map((s) => (name: s['name']?.toString() ?? '', amount: _num(s['amount']) ?? 0)).toList();
}

/// A photo or PDF kept with a transaction.
class Receipt {
  const Receipt({required this.id, required this.filename, required this.contentType});
  final String id;
  final String filename;
  final String contentType;
  bool get isPdf => contentType == 'application/pdf';

  factory Receipt.fromJson(Map<String, dynamic> j) => Receipt(id: j['id'].toString(), filename: j['filename']?.toString() ?? '', contentType: j['content_type']?.toString() ?? '');
}

/// The Amazon order behind a card charge.
class ChargeOrder {
  const ChargeOrder({required this.number, required this.items, this.orderedOn, this.total, this.wholeFoods = false});
  final String number;
  final DateTime? orderedOn;
  final double? total;
  final bool wholeFoods;
  final List<({String title, String? imageUrl, double? price, String? status})> items;

  factory ChargeOrder.fromJson(Map<String, dynamic> j) => ChargeOrder(
        number: j['order_number']?.toString() ?? '',
        orderedOn: DateTime.tryParse(j['ordered_on']?.toString() ?? ''),
        total: _num(j['total']),
        wholeFoods: j['whole_foods'] == true,
        items: AuditorApi._list(j['items']).map((i) => (title: i['title']?.toString() ?? '', imageUrl: i['image_url']?.toString(), price: _num(i['price']), status: i['status']?.toString())).toList(),
      );
}

/// What only one transaction's own page has.
class TransactionExtras {
  const TransactionExtras({this.receipts = const [], this.order});
  final List<Receipt> receipts;
  final ChargeOrder? order;
}

class Page<T> {
  const Page(this.items, {required this.totalPages, required this.totalCount});
  final List<T> items;
  final int totalPages;
  final int totalCount;
}

class Holding {
  const Holding({required this.ticker, required this.name, required this.qty, required this.price, required this.value, this.avgCost});

  final String ticker;
  final String name;
  final double qty;
  final double price;
  final double value;

  /// Average cost per share, when known.
  final double? avgCost;

  /// Known only when Plaid reports a positive average cost (it reports 0 when
  /// it doesn't know, e.g. vested RSU shares).
  bool get hasCost => avgCost != null && avgCost! > 0;
  double? get cost => hasCost ? qty * avgCost! : null;
  double? get gain => hasCost ? value - qty * avgCost! : null;
  double? get gainPercent => hasCost ? (price - avgCost!) / avgCost! * 100 : null;
}

class SeriesPoint {
  const SeriesPoint(this.date, this.value);
  final DateTime date;
  final double value;
}

class CategoryOption {
  const CategoryOption({required this.id, required this.name, this.color, this.parentId});
  final String id;
  final String name;
  final String? color;
  final String? parentId;
}

class ApiException implements Exception {
  ApiException(this.status, [this.message]);
  final int status;
  final String? message;
  bool get unauthorized => status == 401;
  @override
  String toString() => message ?? 'Server said $status';
}

class AuditorApi {
  AuditorApi({http.Client? client, required this.token}) : _client = client ?? http.Client();

  final http.Client _client;
  final String token;

  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? query]) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}$path').replace(
      queryParameters: query?.map((k, v) => MapEntry(k, v is List ? v.map((e) => e.toString()).toList() : v.toString())),
    );
    final res = await _client.get(uri, headers: ApiConfig.getAuthHeaders(token)).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw ApiException(res.statusCode);
    final body = jsonDecode(res.body);
    return body is Map ? body.cast<String, dynamic>() : {'data': body};
  }

  static List<Map<String, dynamic>> _list(dynamic v) =>
      (v as List? ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();

  static int _pages(Map<String, dynamic> body) => ((body['pagination'] as Map?)?['total_pages'] as num?)?.toInt() ?? 1;
  static int _count(Map<String, dynamic> body, int fallback) => ((body['pagination'] as Map?)?['total_count'] as num?)?.toInt() ?? fallback;

  Future<Page<FeedTransaction>> transactions({
    String? accountId,
    String? search,
    bool uncategorized = false,
    DateTime? startDate,
    DateTime? endDate,
    String? merchantId,
    TransactionFilter filter = const TransactionFilter(),
    int page = 1,
    int perPage = 50,
  }) async {
    startDate ??= filter.start;
    endDate ??= filter.end;
    final body = await _get('/api/v1/transactions', {
      if (accountId != null) 'account_id': accountId,
      if (merchantId != null) 'merchant_id': merchantId,
      ...filter.query,
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      if (uncategorized) 'uncategorized': 'true',
      if (startDate != null) 'start_date': _d(startDate),
      if (endDate != null) 'end_date': _d(endDate),
      'page': page,
      'per_page': perPage,
    });
    final items = _list(body['transactions']).map(FeedTransaction.fromJson).toList();
    return Page(items, totalPages: _pages(body), totalCount: _count(body, items.length));
  }

  /// Net worth over a period key (last_7_days, last_30_days, last_90_days,
  /// current_year, last_365_days, all_time).
  Future<List<SeriesPoint>> netWorthSeries(String period) async {
    final body = await _get('/api/v1/balance_sheet', {'period': period});
    final series = (body['net_worth_series'] as Map?)?.cast<String, dynamic>();
    return _list(series?['values'])
        .map((v) => SeriesPoint(DateTime.parse(v['date'].toString()), (v['value'] as num).toDouble()))
        .toList();
  }

  /// Daily balances for one account from [since], oldest first.
  Future<List<SeriesPoint>> balances(String accountId, DateTime since) async {
    final points = <SeriesPoint>[];
    for (var page = 1; page <= 10; page++) {
      final body = await _get('/api/v1/balances', {
        'account_id': accountId,
        'start_date': _d(since),
        'per_page': 100,
        'page': page,
      });
      for (final b in _list(body['balances'])) {
        final cents = (b['balance_cents'] as num?)?.toDouble();
        final date = DateTime.tryParse(b['date']?.toString() ?? '');
        if (cents != null && date != null) points.add(SeriesPoint(date, cents / 100));
      }
      if (page >= _pages(body)) break;
    }
    points.sort((a, b) => a.date.compareTo(b.date));
    return points;
  }

  /// The account's current holdings, largest first.
  Future<List<Holding>> holdings(String accountId) async {
    Future<List<Map<String, dynamic>>> fetch(Map<String, dynamic> q) async =>
        _list((await _get('/api/v1/holdings', {'account_id': accountId, 'per_page': 100, ...q}))['holdings']);

    var rows = await fetch({'date': _d(DateTime.now())});
    if (rows.isEmpty) {
      // No row for today yet: use the newest date the server has.
      final all = await fetch({});
      final latest = all.map((r) => r['date']?.toString() ?? '').fold<String>('', (a, b) => b.compareTo(a) > 0 ? b : a);
      rows = all.where((r) => r['date']?.toString() == latest).toList();
    }
    double num_(dynamic v) => double.tryParse(v?.toString().replaceAll(RegExp(r'[^\d.\-]'), '') ?? '') ?? 0;
    final holdings = rows.map((r) {
      final security = (r['security'] as Map?)?.cast<String, dynamic>() ?? const {};
      final avg = r['avg_cost'];
      return Holding(
        ticker: security['ticker']?.toString() ?? '—',
        name: security['name']?.toString() ?? '',
        qty: num_(r['qty']),
        price: num_(r['price']),
        value: num_(r['amount']),
        avgCost: avg == null ? null : num_(avg is Map ? avg['amount'] : avg),
      );
    }).where((h) => h.qty != 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return holdings;
  }

  Future<List<CategoryOption>> categories() async {
    final body = await _get('/api/v1/categories', {'per_page': 100});
    return _list(body['categories'] ?? body['data']).map((c) => CategoryOption(
          id: c['id'].toString(),
          name: c['name']?.toString() ?? '',
          color: c['color']?.toString(),
          parentId: (c['parent'] as Map?)?['id']?.toString() ?? c['parent_id']?.toString(),
        )).toList();
  }

  Future<List<TagOption>> tags() async {
    final body = await _get('/api/v1/tags');
    return _list(body['tags'] ?? body['data']).map(TagOption.fromJson).toList();
  }

  Future<TagOption> createTag(String name) async => TagOption.fromJson(await _send('POST', '/api/v1/tags', {
        'tag': {'name': name}
      }));

  /// Sends a change and returns the reply, or throws the server's own reason.
  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, dynamic>? body]) async {
    final request = http.Request(method, Uri.parse('${ApiConfig.baseUrl}$path'))
      ..headers.addAll({...ApiConfig.getAuthHeaders(token), 'Content-Type': 'application/json'})
      ..body = jsonEncode(body ?? const {});
    final res = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 30)));
    dynamic reply;
    try {
      reply = res.body.isEmpty ? null : jsonDecode(res.body);
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, reply is Map ? reply['message']?.toString() : null);
    }
    return reply is Map ? reply.cast<String, dynamic>() : const {};
  }

  /// Only what's passed changes; an empty [tagIds] clears the tags.
  Future<void> updateTransaction(String id, {String? categoryId, String? notes, List<String>? tagIds, bool? excluded}) => _send('PATCH', '/api/v1/transactions/$id', {
        'transaction': {
          if (categoryId != null) 'category_id': categoryId,
          if (notes != null) 'notes': notes,
          if (tagIds != null) 'tag_ids': tagIds,
          if (excluded != null) 'excluded': excluded,
        }
      });

  /// Divides [t] into [parts], which must add up to [t]'s whole amount. With
  /// [replace], swaps the parts of a transaction that is already split.
  Future<void> splitTransaction(FeedTransaction t, List<SplitPart> parts, {bool replace = false}) {
    // The server's sign: positive is money out.
    final sign = t.signedCents > 0 ? -1 : 1;
    return _send(replace ? 'PATCH' : 'POST', '/api/v1/transactions/${t.id}/split', {
      'split': {
        'splits': [
          for (final p in parts) {'name': p.name, 'amount': (sign * p.amount).toStringAsFixed(2), if (p.categoryId != null) 'category_id': p.categoryId},
        ],
      },
    });
  }

  /// The parts of a split transaction, given its id or any part's.
  Future<List<SplitPart>> splitParts(String id) async => _list((await _get('/api/v1/transactions/$id/split'))['children'])
      .map(FeedTransaction.fromJson)
      .map((c) => SplitPart(name: c.name, amount: c.amount.abs(), categoryId: c.categoryId, categoryName: c.categoryName))
      .toList();

  Future<void> unsplitTransaction(String id) => _send('DELETE', '/api/v1/transactions/$id/split');

  /// Bills and subscriptions you track, and ones waiting for a yes or no.
  Future<List<RecurringBill>> recurring() async {
    final all = <RecurringBill>[];
    for (var page = 1; page <= 10; page++) {
      final body = await _get('/api/v1/recurring_transactions', {'per_page': 100, 'page': page});
      all.addAll(_list(body['recurring_transactions']).map(RecurringBill.fromJson));
      if (page >= _pages(body)) break;
    }
    return all.where((r) => r.active || r.suggested).toList()..sort((a, b) => a.nextDate.compareTo(b.nextDate));
  }

  Future<void> confirmRecurring(String id) => _send('PATCH', '/api/v1/recurring_transactions/$id', {
        'recurring_transaction': {'status': 'active'}
      });

  Future<void> dismissRecurring(String id) => _send('POST', '/api/v1/recurring_transactions/$id/dismiss');

  Future<void> trackAsBill(String transactionId) => _send('POST', '/api/v1/recurring_transactions/from_transaction', {'transaction_id': transactionId});

  /// A monthly bill typed in by hand, next due on [nextDate].
  Future<void> addBill({required String name, required double amount, required DateTime nextDate, String currency = 'USD'}) => _send('POST', '/api/v1/recurring_transactions', {
        'recurring_transaction': {
          'name': name,
          'amount': amount.toStringAsFixed(2),
          'currency': currency,
          'expected_day_of_month': nextDate.day,
          'last_occurrence_date': _d(DateTime(nextDate.year, nextDate.month - 1, nextDate.day.clamp(1, DateTime(nextDate.year, nextDate.month, 0).day))),
          'next_expected_date': _d(nextDate),
          'status': 'active',
          'occurrence_count': 0,
        }
      });

  /// Spending by category from [start] to [end], against what's usual.
  Future<SpendingComparison> spending(DateTime start, DateTime end) async =>
      SpendingComparison.fromJson(await _get('/api/v1/spending_vs_normal', {'start_date': _d(start), 'end_date': _d(end)}));

  static String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // --- Alerts ----------------------------------------------------------------

  Future<AlertInbox> alerts() async => AlertInbox.fromJson(await _get('/api/v1/alerts'));

  /// Marks [ids] read, or everything.
  Future<void> readAlerts([List<String>? ids]) => _send('POST', '/api/v1/alerts/read', {if (ids != null) 'ids': ids});

  Future<Map<String, dynamic>> updateAlertSettings(Map<String, dynamic> changes) async =>
      ((await _send('PATCH', '/api/v1/alerts/settings', {'settings': changes}))['settings'] as Map).cast<String, dynamic>();

  /// Has the server send this phone's alerts to it; the registration's id.
  Future<String> registerPush({required String token, required String environment, required String deviceKey}) async =>
      (await _send('POST', '/api/v1/push_subscriptions', {'token': token, 'environment': environment, 'platform': 'ios', 'device_key': deviceKey}))['id'].toString();

  Future<void> unregisterPush(String id) => _send('DELETE', '/api/v1/push_subscriptions/$id');

  // --- Goals -----------------------------------------------------------------

  Future<({List<Goal> goals, List<GoalAccount> accounts})> goals() async {
    final body = await _get('/api/v1/goals');
    return (
      goals: _list(body['goals']).map(Goal.fromJson).toList(),
      accounts: _list(body['accounts']).map((a) => GoalAccount(id: a['id'].toString(), name: a['name']?.toString() ?? '', balance: _num(a['balance']))).toList(),
    );
  }

  /// Adds a goal, or changes the one with [id]. [accounts] maps each account
  /// to how much of it counts; null counts all of it.
  Future<void> saveGoal({String? id, required String name, required double target, DateTime? targetDate, String? color, String? notes, required Map<String, double?> accounts}) => _send(id == null ? 'POST' : 'PATCH', id == null ? '/api/v1/goals' : '/api/v1/goals/$id', {
        'goal': {
          'name': name,
          'target_amount': target.toStringAsFixed(2),
          'target_date': targetDate == null ? null : _d(targetDate),
          if (color != null) 'color': color,
          'notes': notes,
          'account_ids': accounts.keys.toList(),
          'allocations': {for (final e in accounts.entries) e.key: e.value?.toStringAsFixed(2)},
        }
      });

  /// pause, resume, complete, reopen, archive or unarchive.
  Future<void> changeGoal(String id, String event) => _send('POST', '/api/v1/goals/$id/transition', {'event': event});

  Future<void> deleteGoal(String id) => _send('DELETE', '/api/v1/goals/$id');

  // --- Stock vesting ---------------------------------------------------------

  Future<VestingPlan> vesting() async => VestingPlan.fromJson(await _get('/api/v1/stock_vests'));

  /// Schedules the unvested shares along the pattern of past vests.
  Future<VestingPlan> projectVests(String symbol) async => VestingPlan.fromJson(await _send('POST', '/api/v1/stock_vests/project', {'symbol': symbol}));

  Future<void> saveVest({String? id, required String symbol, required DateTime date, required double shares}) => _send(id == null ? 'POST' : 'PATCH', id == null ? '/api/v1/stock_vests' : '/api/v1/stock_vests/$id', {
        'stock_vest': {'symbol': symbol, 'vests_on': _d(date), 'shares': shares}
      });

  Future<void> deleteVest(String id) => _send('DELETE', '/api/v1/stock_vests/$id');

  // --- Tax year --------------------------------------------------------------

  /// Without [accountIds], the taxable investment accounts.
  Future<TaxYearSummary> taxYear(int year, {List<String>? accountIds}) async => TaxYearSummary(await _get(_taxPath(year, accountIds)));

  /// The year as a zip of spreadsheets.
  Future<Uint8List> taxExport(int year, {List<String>? accountIds}) => _bytes(_taxPath(year, accountIds, export: true));

  /// Rails wants "account_ids[]" repeated; one blank means none of them.
  static String _taxPath(int year, List<String>? ids, {bool export = false}) {
    final query = ids == null ? '' : '?${(ids.isEmpty ? [''] : ids).map((id) => 'account_ids%5B%5D=$id').join('&')}';
    return '/api/v1/tax_years/$year${export ? '/export' : ''}$query';
  }

  Future<Uint8List> _bytes(String path) async {
    final res = await _client.get(Uri.parse('${ApiConfig.baseUrl}$path'), headers: ApiConfig.getAuthHeaders(token)).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw ApiException(res.statusCode);
    return res.bodyBytes;
  }

  // --- One transaction -------------------------------------------------------

  Future<FeedTransaction> transaction(String id) async => FeedTransaction.fromJson(await _get('/api/v1/transactions/$id'));

  Future<TransactionExtras> transactionExtras(String id) async {
    final body = await _get('/api/v1/transactions/$id');
    final order = body['amazon_order'];
    return TransactionExtras(
      receipts: _list(body['attachments']).map(Receipt.fromJson).toList(),
      order: order is Map ? ChargeOrder.fromJson(order.cast<String, dynamic>()) : null,
    );
  }

  Future<Receipt> addReceipt(String transactionId, String path) async {
    final request = http.MultipartRequest('POST', Uri.parse('${ApiConfig.baseUrl}/api/v1/transactions/$transactionId/attachments'))
      ..headers.addAll(ApiConfig.getAuthHeaders(token))
      ..files.add(await http.MultipartFile.fromPath('file', path));
    final res = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 90)));
    final reply = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode != 201) throw ApiException(res.statusCode, reply is Map ? reply['message']?.toString() : null);
    return Receipt.fromJson((reply as Map).cast<String, dynamic>());
  }

  /// The file itself, or a small picture of it.
  Future<Uint8List> receiptBytes(String transactionId, String id, {bool thumbnail = false}) =>
      _bytes('/api/v1/transactions/$transactionId/attachments/$id${thumbnail ? '?thumbnail=1' : ''}');

  Future<void> deleteReceipt(String transactionId, String id) => _send('DELETE', '/api/v1/transactions/$transactionId/attachments/$id');

  /// Auto-matched transfer pairs waiting to be confirmed.
  Future<Page<PendingTransfer>> pendingTransfers({int page = 1}) async {
    final body = await _get('/api/v1/transfers', {'status': 'pending', 'per_page': 100, 'page': page});
    final items = _list(body['transfers']).map(PendingTransfer.fromJson).toList();
    return Page(items, totalPages: _pages(body), totalCount: _count(body, items.length));
  }

  Future<void> decideTransfer(String id, {required bool confirm}) async {
    final res = await _client
        .post(Uri.parse('${ApiConfig.baseUrl}/api/v1/transfers/$id/${confirm ? 'confirm' : 'reject'}'), headers: ApiConfig.getAuthHeaders(token))
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200 && res.statusCode != 204) throw ApiException(res.statusCode);
  }
}

class PendingTransfer {
  const PendingTransfer({required this.id, required this.date, required this.amount, required this.fromAccount, required this.toAccount, required this.fromName, required this.toName});
  final String id;
  final DateTime date;
  final String amount;
  final String fromAccount;
  final String toAccount;
  final String fromName;
  final String toName;

  factory PendingTransfer.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> side(String k) => (j[k] as Map?)?.cast<String, dynamic>() ?? const {};
    String acct(Map<String, dynamic> t) => ((t['account'] as Map?)?['name'] ?? '').toString();
    final out = side('outflow_transaction'), inn = side('inflow_transaction');
    return PendingTransfer(
      id: j['id'].toString(),
      date: DateTime.tryParse(j['date']?.toString() ?? '') ?? DateTime.now(),
      amount: j['amount']?.toString() ?? '',
      fromAccount: acct(out),
      toAccount: acct(inn),
      fromName: out['name']?.toString() ?? '',
      toName: inn['name']?.toString() ?? '',
    );
  }
}
