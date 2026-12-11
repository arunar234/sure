import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// A buy, sell or other investment activity on an account (server "trade").
class Trade {
  const Trade({
    required this.id,
    required this.date,
    required this.name,
    required this.amount,
    this.qty,
    this.price,
    this.ticker,
    this.activity,
  });

  final String id;
  final DateTime date;
  final String name;

  /// Formatted by the server, e.g. "$1,986.70" (positive = money into the position).
  final String amount;
  final double? qty;
  final String? price;
  final String? ticker;

  /// "Buy", "Sell", "Dividend reinvestment"… as the server labels it.
  final String? activity;

  bool get isSell => (qty ?? 0) < 0;

  factory Trade.fromJson(Map<String, dynamic> json) => Trade(
        id: json['id'].toString(),
        date: DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
        name: json['name']?.toString() ?? '',
        amount: json['amount']?.toString() ?? '',
        qty: double.tryParse(json['qty']?.toString() ?? ''),
        price: json['price']?.toString(),
        ticker: (json['security'] as Map?)?['ticker']?.toString(),
        activity: json['investment_activity_label']?.toString(),
      );
}

class TradesService {
  TradesService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Newest first; up to [maxPages] pages of 100.
  Future<List<Trade>> forAccount({
    required String accessToken,
    required String accountId,
    int maxPages = 5,
  }) async {
    final trades = <Trade>[];
    for (var page = 1; page <= maxPages; page++) {
      final url = Uri.parse('${ApiConfig.baseUrl}/api/v1/trades').replace(queryParameters: {
        'account_id': accountId,
        'page': '$page',
        'per_page': '100',
      });
      final response = await _client
          .get(url, headers: ApiConfig.getAuthHeaders(accessToken))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception(response.statusCode == 401 ? 'unauthorized' : 'Server said ${response.statusCode}');
      }
      final body = (jsonDecode(response.body) as Map).cast<String, dynamic>();
      trades.addAll((body['trades'] as List? ?? const [])
          .whereType<Map>()
          .map((t) => Trade.fromJson(t.cast<String, dynamic>())));
      final totalPages = ((body['pagination'] as Map?)?['total_pages'] as num?)?.toInt() ?? 1;
      if (page >= totalPages) break;
    }
    return trades;
  }
}
