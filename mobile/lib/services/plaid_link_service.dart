import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';

/// How a Plaid Link run ended.
class PlaidLinkOutcome {
  const PlaidLinkOutcome(this.status, {this.name, this.message});
  final String status; // success, cancelled, error
  final String? name;
  final String? message;

  bool get success => status == 'success';

  factory PlaidLinkOutcome.fromCallback(String? url) {
    if (url == null) return const PlaidLinkOutcome('cancelled');
    final q = Uri.parse(url).queryParameters;
    String? blank(String? v) => (v == null || v.isEmpty) ? null : v;
    return PlaidLinkOutcome(q['status'] ?? 'error', name: blank(q['name']), message: blank(q['message']));
  }
}

/// Runs Plaid Link from the app: the server issues a short-lived link to its
/// Plaid page, which opens in a secure in-app browser and comes back through
/// the auditor-app:// scheme when Plaid is done.
class PlaidLinkService {
  PlaidLinkService({http.Client? client, Future<String?> Function(String url, {required bool fresh})? browser})
      : _client = client ?? http.Client(),
        _browser = browser ?? _openSecureBrowser;

  final http.Client _client;
  final Future<String?> Function(String url, {required bool fresh}) _browser;

  static const _channel = MethodChannel('auditor/web_auth');
  static const callbackScheme = 'auditor-app';
  static bool get isSupported => !kIsWeb && Platform.isIOS;

  /// [accountableType] connects a new bank (Depository, CreditCard, Investment,
  /// Loan); [plaidItemId] reconnects or widens an existing connection.
  /// [addAccounts] with [plaidItemId] lets the person pick accounts opened
  /// since they first connected, like a new card at the same bank.
  Future<PlaidLinkOutcome> run({required String accessToken, String? accountableType, String? plaidItemId, bool addAccounts = false}) async {
    final res = await _client
        .post(Uri.parse('${ApiConfig.baseUrl}/api/v1/plaid_link_sessions'),
            headers: {...ApiConfig.getAuthHeaders(accessToken), 'Content-Type': 'application/json'},
            body: jsonEncode({
              if (accountableType != null) 'accountable_type': accountableType,
              if (plaidItemId != null) 'plaid_item_id': plaidItemId,
              if (addAccounts) 'add_accounts': true,
            }))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 201) {
      String message = "Couldn't start Plaid (server said ${res.statusCode}).";
      try {
        final body = jsonDecode(res.body);
        if (body is Map && body['message'] != null) message = body['message'].toString();
      } catch (_) {}
      return PlaidLinkOutcome('error', message: message);
    }
    final url = (jsonDecode(res.body) as Map)['url'].toString();
    try {
      // A new bank gets a clean browser, so the last bank's sign-in isn't reused.
      return PlaidLinkOutcome.fromCallback(await _browser(url, fresh: plaidItemId == null));
    } on PlatformException catch (e) {
      return PlaidLinkOutcome('error', message: e.message ?? "Couldn't open the sign-in sheet.");
    }
  }

  static Future<String?> _openSecureBrowser(String url, {required bool fresh}) =>
      _channel.invokeMethod<String>('start', {'url': url, 'callbackScheme': callbackScheme, 'ephemeral': fresh});
}
