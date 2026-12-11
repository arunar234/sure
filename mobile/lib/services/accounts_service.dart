import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/account.dart';
import 'api_config.dart';

class AccountsService {
  AccountsService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// The page size older versions fetched; a cache of exactly this many
  /// accounts may be a truncated first page.
  static const int legacyPageSize = 25;

  /// The API caps `per_page` at 100.
  static const int maxPerPage = 100;

  /// Upper bound on the pages [getAllAccounts] follows, so a bad `total_pages`
  /// cannot loop forever.
  static const int maxPages = 100;

  /// Fetches every page of accounts the user can access.
  ///
  /// Returns the same shape as [getAccounts], with all pages' accounts in
  /// `accounts` and the last page's `pagination`. If any page fails, that
  /// page's failure is returned and no accounts are, so a caller never
  /// replaces its cache with a partial list.
  Future<Map<String, dynamic>> getAllAccounts({
    required String accessToken,
    int perPage = maxPerPage,
  }) async {
    final accounts = <Account>[];
    Map<String, dynamic>? pagination;
    var page = 1;
    var totalPages = 1;

    while (page <= totalPages && page <= maxPages) {
      final result = await getAccounts(
        accessToken: accessToken,
        page: page,
        perPage: perPage,
      );
      if (result['success'] != true) return result;

      accounts.addAll((result['accounts'] as List<dynamic>).cast<Account>());
      pagination = result['pagination'] as Map<String, dynamic>?;
      totalPages = (pagination?['total_pages'] as num?)?.toInt() ?? 1;
      if (totalPages > maxPages) {
        return {
          'success': false,
          'error': 'Too many account pages to load ($totalPages)',
        };
      }
      page++;
    }

    return {
      'success': true,
      'accounts': accounts,
      'pagination': pagination,
    };
  }

  Future<Map<String, dynamic>> getAccounts({
    required String accessToken,
    int page = 1,
    int perPage = 25,
  }) async {
    try {
      final url = Uri.parse(
        '${ApiConfig.baseUrl}/api/v1/accounts?page=$page&per_page=$perPage',
      );

      final response = await _client
          .get(
            url,
            headers: ApiConfig.getAuthHeaders(accessToken),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        final accountsList = (responseData['accounts'] as List)
            .map((json) => Account.fromJson(json))
            .toList();

        return {
          'success': true,
          'accounts': accountsList,
          'pagination': responseData['pagination'],
        };
      } else if (response.statusCode == 401) {
        return {
          'success': false,
          'error': 'unauthorized',
          'message': 'Session expired. Please login again.',
        };
      } else {
        final responseData = jsonDecode(response.body);
        return {
          'success': false,
          'error': responseData['error'] ?? 'Failed to fetch accounts',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'error': 'Network error: ${e.toString()}',
      };
    }
  }

  /// Turns an account's "exclude from net worth" preference on or off and
  /// returns the updated account, or null if the server refused.
  Future<Account?> setExcludeFromNetWorth({
    required String accessToken,
    required String accountId,
    required bool exclude,
  }) async {
    final response = await _client
        .patch(
          Uri.parse('${ApiConfig.baseUrl}/api/v1/accounts/$accountId'),
          headers: {...ApiConfig.getAuthHeaders(accessToken), 'Content-Type': 'application/json'},
          body: jsonEncode({'exclude_from_net_worth': exclude}),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return null;
    return Account.fromJson((jsonDecode(response.body) as Map).cast<String, dynamic>());
  }

  /// Every account the user can see, including disabled ones, for the
  /// account settings screen.
  Future<List<Account>> getAccountsForSettings({required String accessToken}) async {
    final accounts = <Account>[];
    for (var page = 1; page <= maxPages; page++) {
      final response = await _client
          .get(
            Uri.parse('${ApiConfig.baseUrl}/api/v1/accounts?page=$page&per_page=$maxPerPage&include_disabled=true'),
            headers: ApiConfig.getAuthHeaders(accessToken),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) throw AccountsApiException(response.statusCode);
      final body = (jsonDecode(response.body) as Map).cast<String, dynamic>();
      accounts.addAll((body['accounts'] as List? ?? const [])
          .whereType<Map>()
          .map((a) => Account.fromJson(a.cast<String, dynamic>())));
      final totalPages = ((body['pagination'] as Map?)?['total_pages'] as num?)?.toInt() ?? 1;
      if (page >= totalPages) break;
    }
    return accounts;
  }

  /// Changes account settings; only the given fields are sent.
  Future<Account> updateAccount({
    required String accessToken,
    required String accountId,
    String? name,
    bool? excludeFromNetWorth,
    bool? excludeFromReports,
    bool? active,
  }) async {
    final response = await _client
        .patch(
          Uri.parse('${ApiConfig.baseUrl}/api/v1/accounts/$accountId'),
          headers: {...ApiConfig.getAuthHeaders(accessToken), 'Content-Type': 'application/json'},
          body: jsonEncode({
            if (name != null) 'name': name,
            if (excludeFromNetWorth != null) 'exclude_from_net_worth': excludeFromNetWorth,
            if (excludeFromReports != null) 'exclude_from_reports': excludeFromReports,
            if (active != null) 'active': active,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw AccountsApiException(response.statusCode, body: response.body);
    return Account.fromJson((jsonDecode(response.body) as Map).cast<String, dynamic>());
  }

  /// Asks the server to pull this account from its bank now.
  Future<void> syncAccount({required String accessToken, required String accountId}) async {
    final response = await _client
        .post(Uri.parse('${ApiConfig.baseUrl}/api/v1/accounts/$accountId/sync'),
            headers: ApiConfig.getAuthHeaders(accessToken))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 202 && response.statusCode != 200) {
      throw AccountsApiException(response.statusCode, body: response.body);
    }
  }
}

class AccountsApiException implements Exception {
  AccountsApiException(this.statusCode, {this.body});
  final int statusCode;
  final String? body;

  /// The server's message, when it sent one.
  String get message {
    try {
      final decoded = jsonDecode(body ?? '');
      if (decoded is Map && decoded['message'] is String) return decoded['message'] as String;
    } catch (_) {}
    return statusCode == 403 ? "You can't change this account." : 'Server said $statusCode';
  }

  @override
  String toString() => message;
}
