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
      raw: j,
    );
  }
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

  Future<void> updateTransaction(String id, {String? categoryId, String? notes}) async {
    final res = await _client
        .patch(
          Uri.parse('${ApiConfig.baseUrl}/api/v1/transactions/$id'),
          headers: {...ApiConfig.getAuthHeaders(token), 'Content-Type': 'application/json'},
          body: jsonEncode({
            'transaction': {
              if (categoryId != null) 'category_id': categoryId,
              if (notes != null) 'notes': notes,
            }
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw ApiException(res.statusCode);
  }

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
