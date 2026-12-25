import 'dart:convert';

import 'package:http/http.dart' as http;

import '../services/api_config.dart';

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
  const SpendingRow({required this.name, required this.total, this.normal, this.color, this.children = const []});
  final String name;
  final double total;
  final double? normal;
  final String? color;
  final List<SpendingRow> children;

  double? get change => normal == null ? null : total - normal!;

  factory SpendingRow.fromJson(Map<String, dynamic> j) => SpendingRow(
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
    int page = 1,
    int perPage = 50,
  }) async {
    final body = await _get('/api/v1/transactions', {
      if (accountId != null) 'account_id': accountId,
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
