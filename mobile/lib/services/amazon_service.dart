import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';

/// One reconciliation bucket (Missing credit, Pending, Confirmed, …) with the
/// server's own labels, so the app wording matches the web Amazon page.
class AmazonBucket {
  const AmazonBucket({
    required this.key,
    required this.count,
    required this.label,
    required this.title,
    required this.description,
    required this.atRisk,
  });

  final String key;
  final int count;
  final String label;
  final String title;
  final String description;
  final bool atRisk;

  factory AmazonBucket.fromJson(Map<String, dynamic> json) => AmazonBucket(
        key: json['key']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        label: json['label']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        atRisk: json['at_risk'] == true,
      );
}

/// A return or refund, sorted into a bucket by the server.
class AmazonRow {
  const AmazonRow({
    required this.bucket,
    required this.title,
    this.amazonAccount,
    this.imageUrl,
    this.amount,
    this.note,
    this.statusDetail,
    this.refundedOn,
    this.paymentMethod,
    this.orderedOn,
    this.orderTotal,
  });

  final String bucket;
  final String title;
  final String? amazonAccount;
  final String? imageUrl;
  final double? amount;
  final String? note;
  final String? statusDetail;
  final DateTime? refundedOn;
  final String? paymentMethod;
  final DateTime? orderedOn;
  final double? orderTotal;

  factory AmazonRow.fromJson(Map<String, dynamic> json) => AmazonRow(
        bucket: json['bucket']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        amazonAccount: json['amazon_account']?.toString(),
        imageUrl: json['image_url']?.toString(),
        amount: (json['amount'] as num?)?.toDouble(),
        note: json['note']?.toString(),
        statusDetail: json['status_detail']?.toString(),
        refundedOn: DateTime.tryParse(json['refunded_on']?.toString() ?? ''),
        paymentMethod: json['payment_method']?.toString(),
        orderedOn: DateTime.tryParse(json['ordered_on']?.toString() ?? ''),
        orderTotal: (json['order_total'] as num?)?.toDouble(),
      );
}

/// A page the Amazon browser sent, for the sync log.
class AmazonCapture {
  const AmazonCapture({
    required this.account,
    required this.kind,
    required this.found,
    required this.added,
    required this.createdAt,
    this.error,
  });

  final String account;
  final String kind;
  final int found;
  final int added;
  final String? error;
  final DateTime? createdAt;

  factory AmazonCapture.fromJson(Map<String, dynamic> json) => AmazonCapture(
        account: json['account']?.toString() ?? '',
        kind: json['kind']?.toString() ?? 'other',
        found: (json['found'] as num?)?.toInt() ?? 0,
        added: (json['new'] as num?)?.toInt() ?? 0,
        error: json['error']?.toString(),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal(),
      );
}

/// Whether the server fetches this Amazon login on its own.
class AmazonAutoSync {
  const AmazonAutoSync({required this.account, required this.enabled, this.status, this.checkedAt, this.error});

  final String account;
  final bool enabled;
  final String? status;
  final DateTime? checkedAt;
  final String? error;

  /// Amazon signed the login out or asked for a check: only the app can fix it.
  bool get needsSignIn => enabled && (status == 'signed_out' || status == 'blocked');

  factory AmazonAutoSync.fromAccountJson(Map<String, dynamic> json) {
    final a = json['auto_sync'] is Map ? (json['auto_sync'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    return AmazonAutoSync(
      account: json['name']?.toString() ?? '',
      enabled: a['enabled'] == true,
      status: a['status']?.toString(),
      checkedAt: DateTime.tryParse(a['checked_at']?.toString() ?? '')?.toLocal(),
      error: a['error']?.toString(),
    );
  }
}

class AmazonOrderItem {
  const AmazonOrderItem({required this.title, this.imageUrl, this.status});
  final String title;
  final String? imageUrl;
  final String? status;
}

/// An Amazon or Whole Foods order, newest first.
class AmazonOrderSummary {
  const AmazonOrderSummary({
    required this.orderNumber,
    required this.items,
    this.orderedOn,
    this.total,
    this.status,
    this.wholeFoods = false,
    this.cancelled = false,
    this.amazonAccount,
  });

  final String orderNumber;
  final DateTime? orderedOn;
  final double? total;
  final String? status;
  final bool wholeFoods;
  final bool cancelled;
  final String? amazonAccount;
  final List<AmazonOrderItem> items;

  String get title {
    if (items.isEmpty) return wholeFoods ? 'Whole Foods Market' : 'Order $orderNumber';
    final first = items.first.title;
    return items.length == 1 ? first : '$first + ${items.length - 1} more';
  }

  factory AmazonOrderSummary.fromJson(Map<String, dynamic> json) => AmazonOrderSummary(
        orderNumber: json['order_number']?.toString() ?? '',
        orderedOn: DateTime.tryParse(json['ordered_on']?.toString() ?? ''),
        total: (json['total'] as num?)?.toDouble(),
        status: (json['status']?.toString() ?? '').isEmpty ? null : json['status'].toString(),
        wholeFoods: json['whole_foods'] == true,
        cancelled: json['cancelled'] == true,
        amazonAccount: json['amazon_account']?.toString(),
        items: ((json['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((i) => AmazonOrderItem(
                  title: i['title']?.toString() ?? '',
                  imageUrl: (i['image_url']?.toString() ?? '').isEmpty ? null : i['image_url'].toString(),
                  status: i['status']?.toString(),
                ))
            .where((i) => i.title.isNotEmpty)
            .toList(),
      );
}

class AmazonReconciliation {
  const AmazonReconciliation({
    this.autoSync = const [],
    this.recentOrders = const [],
    required this.accountNames,
    required this.includeStoreCard,
    required this.currency,
    required this.moneyAtRisk,
    required this.notShippedTotal,
    required this.buckets,
    required this.rows,
    required this.recentCaptures,
  });

  final List<String> accountNames;
  final bool includeStoreCard;
  final String currency;
  final double moneyAtRisk;
  final double notShippedTotal;
  final List<AmazonBucket> buckets;
  final List<AmazonRow> rows;
  final List<AmazonCapture> recentCaptures;
  final List<AmazonAutoSync> autoSync;
  final List<AmazonOrderSummary> recentOrders;

  bool get autoSyncNeedsSignIn => autoSync.any((a) => a.needsSignIn);
  bool get autoSyncEnabled => autoSync.any((a) => a.enabled);

  int get atRiskCount => buckets.where((b) => b.atRisk).fold(0, (sum, b) => sum + b.count);

  List<AmazonRow> rowsIn(String bucket) => rows.where((r) => r.bucket == bucket).toList();

  factory AmazonReconciliation.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> list(String key) => (json[key] as List? ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    return AmazonReconciliation(
      accountNames: list('accounts').map((a) => a['name']?.toString() ?? '').toList(),
      includeStoreCard: json['include_store_card'] != false,
      currency: json['currency']?.toString() ?? 'USD',
      moneyAtRisk: (json['money_at_risk'] as num?)?.toDouble() ?? 0,
      notShippedTotal: (json['not_shipped_total'] as num?)?.toDouble() ?? 0,
      buckets: list('buckets').map(AmazonBucket.fromJson).toList(),
      rows: list('rows').map(AmazonRow.fromJson).toList(),
      recentCaptures: list('recent_captures').map(AmazonCapture.fromJson).toList(),
      autoSync: list('accounts').map(AmazonAutoSync.fromAccountJson).toList(),
      recentOrders: list('recent_orders').map(AmazonOrderSummary.fromJson).toList(),
    );
  }
}

class AmazonApiException implements Exception {
  AmazonApiException(this.message, {this.unauthorized = false});
  final String message;
  final bool unauthorized;
  @override
  String toString() => message;
}

class AmazonService {
  AmazonService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<AmazonReconciliation> fetch({
    required String accessToken,
    bool includeStoreCard = true,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/api/v1/amazon')
        .replace(queryParameters: includeStoreCard ? null : {'store_card': '0'});
    final response = await _client
        .get(url, headers: ApiConfig.getAuthHeaders(accessToken))
        .timeout(const Duration(seconds: 30));
    _check(response);
    return AmazonReconciliation.fromJson(
      (jsonDecode(response.body) as Map).cast<String, dynamic>(),
    );
  }

  Future<void> reparse({required String accessToken}) async {
    final response = await _client
        .post(
          Uri.parse('${ApiConfig.baseUrl}/api/v1/amazon/reparse'),
          headers: ApiConfig.getAuthHeaders(accessToken),
        )
        .timeout(const Duration(minutes: 2));
    _check(response);
  }

  /// Asks the server to fetch new orders and payments now; it runs in the
  /// background, so reload a little later to see them.
  Future<void> syncNow({required String accessToken}) async {
    final response = await _client
        .post(Uri.parse('${ApiConfig.baseUrl}/api/v1/amazon/sync'), headers: ApiConfig.getAuthHeaders(accessToken))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 404) return; // older server without auto-sync
    _check(response);
  }

  void _check(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    if (response.statusCode == 401) {
      throw AmazonApiException('unauthorized', unauthorized: true);
    }
    if (response.statusCode == 404) {
      throw AmazonApiException('This server has no Amazon feature yet. Update the Auditor server.');
    }
    throw AmazonApiException('Server said ${response.statusCode}');
  }
}

/// Opens the native iOS Amazon browser (ios/Runner/AmazonBrowser.swift). It
/// asks back over the same channel for auth headers before each upload.
class AmazonSyncChannel {
  AmazonSyncChannel._();

  static const _channel = MethodChannel('auditor/amazon_sync');
  static Future<String?> Function()? _tokenLoader;

  static bool get isSupported => !kIsWeb && Platform.isIOS;

  /// Completes when the user closes the browser.
  static Future<void> open({required Future<String?> Function() tokenLoader}) async {
    _tokenLoader = tokenLoader;
    _channel.setMethodCallHandler(_handle);
    await _channel.invokeMethod<void>('open');
  }

  static Future<Object?> _handle(MethodCall call) async {
    if (call.method != 'authHeaders') throw MissingPluginException(call.method);
    final token = await _tokenLoader?.call();
    if (token == null) {
      throw PlatformException(code: 'signed_out', message: 'Sign in to Auditor first.');
    }
    return {
      'baseUrl': ApiConfig.baseUrl,
      'headers': ApiConfig.getAuthHeaders(token),
    };
  }
}
