import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'log_service.dart';

/// Asks the server to pull the latest data from linked banks (Plaid etc.) and
/// waits for it to finish, so opening the app shows current balances.
///
/// The server sync only imports what the bank provider already has; it does
/// not request a paid Plaid transactions refresh.
class BankSyncService {
  BankSyncService({http.Client? client, Duration? pollInterval, Duration? timeout})
      : _client = client ?? http.Client(),
        _pollInterval = pollInterval ?? const Duration(seconds: 3),
        _timeout = timeout ?? const Duration(minutes: 2);

  final http.Client _client;
  final Duration _pollInterval;
  final Duration _timeout;

  /// Starts a family sync and completes when it finishes. Returns true when
  /// the sync completed, false if it failed, timed out or could not start.
  Future<bool> syncAndWait({required String accessToken}) async {
    try {
      final start = await _client
          .post(Uri.parse('${ApiConfig.baseUrl}/api/v1/sync'),
              headers: ApiConfig.getAuthHeaders(accessToken))
          .timeout(const Duration(seconds: 20));
      if (start.statusCode != 202 && start.statusCode != 200) return false;

      final id = (jsonDecode(start.body) as Map)['id']?.toString();
      if (id == null || id.isEmpty) return false;

      final deadline = DateTime.now().add(_timeout);
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(_pollInterval);
        final res = await _client
            .get(Uri.parse('${ApiConfig.baseUrl}/api/v1/syncs/$id'),
                headers: ApiConfig.getAuthHeaders(accessToken))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) return false;
        final data = (jsonDecode(res.body) as Map)['data'];
        if (data is Map && data['terminal'] == true) {
          return data['status'] == 'completed';
        }
      }
      return false;
    } catch (e) {
      LogService.instance.warning('BankSyncService', 'Bank sync failed: ${e.runtimeType}');
      return false;
    }
  }
}
