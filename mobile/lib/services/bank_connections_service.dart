import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// A bank connection (e.g. one Plaid login) and how it syncs.
class BankConnection {
  const BankConnection({
    required this.id,
    required this.providerType,
    required this.provider,
    required this.name,
    required this.institution,
    required this.status,
    required this.requiresUpdate,
    required this.syncing,
    required this.summary,
    required this.linkedCount,
    required this.totalCount,
    this.lastSyncedAt,
    this.errorMessage,
    this.intervalMinutes,
    this.nextRunAt,
    this.intervalOptions = const [],
    this.missingDataProducts = const [],
  });

  final String id;
  final String providerType;
  final String provider;
  final String name;
  final String institution;
  final String status;
  final bool requiresUpdate;
  final bool syncing;
  final String summary;
  final int linkedCount;
  final int totalCount;
  final DateTime? lastSyncedAt;
  final String? errorMessage;

  /// Own sync cadence in minutes; null means only the nightly sync.
  final int? intervalMinutes;
  final DateTime? nextRunAt;
  final List<int> intervalOptions;

  /// Plaid data the bank offers that this connection hasn't been allowed to
  /// share yet (e.g. "liabilities").
  final List<String> missingDataProducts;

  bool get schedulable => intervalOptions.isNotEmpty;
  bool get hasError => requiresUpdate || errorMessage != null || status == 'requires_update' || status == 'error';

  factory BankConnection.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(dynamic v) => v is Map ? v.cast<String, dynamic>() : const {};
    final sync = m(j['sync']);
    final latest = m(sync['latest']);
    final error = m(latest['error']);
    final schedule = j['sync_schedule'] is Map ? m(j['sync_schedule']) : null;
    final accounts = m(j['accounts']);
    return BankConnection(
      id: j['id'].toString(),
      providerType: j['provider_type']?.toString() ?? '',
      provider: j['provider']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      institution: m(j['institution'])['name']?.toString() ?? j['name']?.toString() ?? '',
      status: j['status']?.toString() ?? '',
      requiresUpdate: j['requires_update'] == true,
      syncing: sync['syncing'] == true,
      summary: sync['status_summary']?.toString() ?? '',
      linkedCount: (accounts['linked_count'] as num?)?.toInt() ?? 0,
      totalCount: (accounts['total_count'] as num?)?.toInt() ?? 0,
      lastSyncedAt: DateTime.tryParse(sync['last_synced_at']?.toString() ?? '')?.toLocal(),
      errorMessage: (error['present'] == true || error['message'] != null) ? (error['message']?.toString() ?? 'The last sync failed.') : null,
      intervalMinutes: (schedule?['interval_minutes'] as num?)?.toInt(),
      nextRunAt: DateTime.tryParse(schedule?['next_run_at']?.toString() ?? '')?.toLocal(),
      intervalOptions: ((schedule?['options'] as List?) ?? const []).whereType<num>().map((e) => e.toInt()).toList(),
      missingDataProducts: ((j['missing_data_products'] as List?) ?? const []).map((e) => e.toString()).toList(),
    );
  }
}

class BankConnectionsService {
  BankConnectionsService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<List<BankConnection>> list({required String accessToken}) async {
    final res = await _client
        .get(Uri.parse('${ApiConfig.baseUrl}/api/v1/provider_connections'), headers: ApiConfig.getAuthHeaders(accessToken))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('Server said ${res.statusCode}');
    final body = jsonDecode(res.body);
    final list = body is Map ? body['data'] : body;
    return (list as List? ?? const []).whereType<Map>().map((c) => BankConnection.fromJson(c.cast<String, dynamic>())).toList();
  }

  Uri _member(BankConnection c, String action) =>
      Uri.parse('${ApiConfig.baseUrl}/api/v1/provider_connections/${c.id}/$action').replace(queryParameters: {'provider_type': c.providerType});

  Future<BankConnection> syncNow({required String accessToken, required BankConnection connection}) async {
    final res = await _client.post(_member(connection, 'sync'), headers: ApiConfig.getAuthHeaders(accessToken)).timeout(const Duration(seconds: 30));
    if (res.statusCode != 202 && res.statusCode != 200) throw Exception('Server said ${res.statusCode}');
    return BankConnection.fromJson((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }

  /// [minutes] null leaves the connection to the nightly sync.
  Future<BankConnection> setSchedule({required String accessToken, required BankConnection connection, int? minutes}) async {
    final res = await _client
        .patch(_member(connection, 'schedule'),
            headers: {...ApiConfig.getAuthHeaders(accessToken), 'Content-Type': 'application/json'},
            body: jsonEncode({'interval_minutes': minutes}))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('Server said ${res.statusCode}');
    return BankConnection.fromJson((jsonDecode(res.body) as Map).cast<String, dynamic>());
  }
}
