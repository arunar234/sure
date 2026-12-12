import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// Categories, tags, merchants and rules as Settings › Manage edits them.
class CatalogCategory {
  const CatalogCategory({required this.id, required this.name, required this.color, this.parentId, this.parentName, this.subcategoriesCount = 0});

  final String id;
  final String name;
  final String color;
  final String? parentId;
  final String? parentName;
  final int subcategoriesCount;

  factory CatalogCategory.fromJson(Map<String, dynamic> j) {
    final parent = j['parent'] is Map ? (j['parent'] as Map).cast<String, dynamic>() : null;
    return CatalogCategory(
      id: j['id'].toString(),
      name: j['name']?.toString() ?? '',
      color: j['color']?.toString() ?? '#737373',
      parentId: parent?['id']?.toString(),
      parentName: parent?['name']?.toString(),
      subcategoriesCount: (j['subcategories_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class CatalogTag {
  const CatalogTag({required this.id, required this.name, required this.color});

  final String id;
  final String name;
  final String color;

  factory CatalogTag.fromJson(Map<String, dynamic> j) =>
      CatalogTag(id: j['id'].toString(), name: j['name']?.toString() ?? '', color: j['color']?.toString() ?? '#737373');
}

class CatalogMerchant {
  const CatalogMerchant({required this.id, required this.name, required this.type, this.color, this.websiteUrl, this.logoUrl});

  final String id;
  final String name;
  final String type;
  final String? color;
  final String? websiteUrl;
  final String? logoUrl;

  /// Shared with other families and named by the bank; editing makes a copy.
  bool get fromBank => type == 'ProviderMerchant';

  factory CatalogMerchant.fromJson(Map<String, dynamic> j) => CatalogMerchant(
        id: j['id'].toString(),
        name: j['name']?.toString() ?? '',
        type: j['type']?.toString() ?? 'FamilyMerchant',
        color: j['color']?.toString(),
        websiteUrl: (j['website_url']?.toString() ?? '').isEmpty ? null : j['website_url'].toString(),
        logoUrl: (j['logo_url']?.toString() ?? '').isEmpty ? null : j['logo_url'].toString(),
      );
}

class RuleCondition {
  const RuleCondition({required this.type, required this.operator, this.value, this.subConditions = const []});

  final String type;
  final String operator;
  final String? value;
  final List<RuleCondition> subConditions;

  factory RuleCondition.fromJson(Map<String, dynamic> j) => RuleCondition(
        type: j['condition_type']?.toString() ?? '',
        operator: j['operator']?.toString() ?? '',
        value: j['value']?.toString(),
        subConditions: ((j['sub_conditions'] as List?) ?? const []).whereType<Map>().map((c) => RuleCondition.fromJson(c.cast<String, dynamic>())).toList(),
      );

  Map<String, dynamic> toJson() => {
        'condition_type': type,
        'operator': operator,
        'value': value,
        if (subConditions.isNotEmpty) 'sub_conditions': subConditions.map((c) => c.toJson()).toList(),
      };
}

class RuleAction {
  const RuleAction({required this.type, this.value});

  final String type;

  /// A string, or a list of ids for set_transaction_tags.
  final Object? value;

  factory RuleAction.fromJson(Map<String, dynamic> j) => RuleAction(type: j['action_type']?.toString() ?? '', value: j['value']);

  Map<String, dynamic> toJson() => {'action_type': type, 'value': value};
}

class CatalogRule {
  const CatalogRule({required this.id, required this.active, required this.conditions, required this.actions, this.name, this.effectiveDate});

  final String id;
  final String? name;
  final bool active;
  final DateTime? effectiveDate;
  final List<RuleCondition> conditions;
  final List<RuleAction> actions;

  factory CatalogRule.fromJson(Map<String, dynamic> j) => CatalogRule(
        id: j['id'].toString(),
        name: (j['name']?.toString() ?? '').isEmpty ? null : j['name'].toString(),
        active: j['active'] == true,
        effectiveDate: DateTime.tryParse(j['effective_date']?.toString() ?? ''),
        conditions: ((j['conditions'] as List?) ?? const []).whereType<Map>().map((c) => RuleCondition.fromJson(c.cast<String, dynamic>())).toList(),
        actions: ((j['actions'] as List?) ?? const []).whereType<Map>().map((a) => RuleAction.fromJson(a.cast<String, dynamic>())).toList(),
      );
}

/// Thrown with the server's own message when it refuses a change.
class CatalogException implements Exception {
  CatalogException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CatalogService {
  CatalogService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static const _timeout = Duration(seconds: 30);

  Map<String, String> _headers(String token) => {...ApiConfig.getAuthHeaders(token), 'Content-Type': 'application/json'};

  Uri _uri(String path, [Map<String, String>? query]) => Uri.parse('${ApiConfig.baseUrl}/api/v1/$path').replace(queryParameters: query);

  dynamic _decode(http.Response res, {Set<int> ok = const {200}}) {
    if (!ok.contains(res.statusCode)) {
      String message = 'Server said ${res.statusCode}';
      try {
        final body = jsonDecode(res.body);
        if (body is Map) message = (body['message'] ?? body['error'] ?? message).toString();
      } catch (_) {}
      throw CatalogException(message);
    }
    return res.body.isEmpty ? null : jsonDecode(res.body);
  }

  Map<String, dynamic> _map(dynamic v) => (v as Map).cast<String, dynamic>();

  // Categories

  Future<List<CatalogCategory>> categories(String token) async {
    final all = <CatalogCategory>[];
    for (var page = 1; page < 50; page++) {
      final body = _map(_decode(await _client.get(_uri('categories', {'page': '$page', 'per_page': '100'}), headers: _headers(token)).timeout(_timeout)));
      all.addAll(((body['categories'] as List?) ?? const []).whereType<Map>().map((c) => CatalogCategory.fromJson(c.cast<String, dynamic>())));
      final pages = (_map(body['pagination'] ?? const {})['total_pages'] as num?)?.toInt() ?? 1;
      if (page >= pages) break;
    }
    return all;
  }

  Future<CatalogCategory> saveCategory(String token, {String? id, required String name, required String color, String? parentId}) async {
    final payload = jsonEncode({'category': {'name': name, 'color': color, 'parent_id': parentId ?? ''}});
    final res = id == null
        ? await _client.post(_uri('categories'), headers: _headers(token), body: payload).timeout(_timeout)
        : await _client.patch(_uri('categories/$id'), headers: _headers(token), body: payload).timeout(_timeout);
    return CatalogCategory.fromJson(_map(_decode(res, ok: {200, 201})));
  }

  /// Transactions move to [replacementId], or become uncategorized.
  Future<void> deleteCategory(String token, String id, {String? replacementId}) async {
    _decode(await _client.delete(_uri('categories/$id', replacementId == null ? null : {'replacement_id': replacementId}), headers: _headers(token)).timeout(_timeout), ok: {204});
  }

  Future<int> mergeCategories(String token, {required String targetId, required List<String> sourceIds}) async {
    final body = _decode(await _client.post(_uri('categories/merge'), headers: _headers(token), body: jsonEncode({'target_id': targetId, 'source_ids': sourceIds})).timeout(_timeout));
    return (_map(body)['merged_count'] as num?)?.toInt() ?? 0;
  }

  // Tags

  Future<List<CatalogTag>> tags(String token) async {
    final body = _decode(await _client.get(_uri('tags'), headers: _headers(token)).timeout(_timeout));
    final list = body is Map ? (body['tags'] ?? body['data']) : body;
    return ((list as List?) ?? const []).whereType<Map>().map((t) => CatalogTag.fromJson(t.cast<String, dynamic>())).toList();
  }

  Future<CatalogTag> saveTag(String token, {String? id, required String name, required String color}) async {
    final payload = jsonEncode({'tag': {'name': name, 'color': color}});
    final res = id == null
        ? await _client.post(_uri('tags'), headers: _headers(token), body: payload).timeout(_timeout)
        : await _client.patch(_uri('tags/$id'), headers: _headers(token), body: payload).timeout(_timeout);
    return CatalogTag.fromJson(_map(_decode(res, ok: {200, 201})));
  }

  Future<void> deleteTag(String token, String id) async {
    _decode(await _client.delete(_uri('tags/$id'), headers: _headers(token)).timeout(_timeout), ok: {200, 204});
  }

  // Merchants

  Future<List<CatalogMerchant>> merchants(String token) async {
    final body = _decode(await _client.get(_uri('merchants'), headers: _headers(token)).timeout(_timeout));
    final list = body is Map ? (body['merchants'] ?? body['data']) : body;
    return ((list as List?) ?? const []).whereType<Map>().map((m) => CatalogMerchant.fromJson(m.cast<String, dynamic>())).toList();
  }

  Future<CatalogMerchant> updateMerchant(String token, String id, {required String name, String? websiteUrl, String? color}) async {
    final payload = jsonEncode({'merchant': {'name': name, 'website_url': websiteUrl ?? '', if (color != null) 'color': color}});
    return CatalogMerchant.fromJson(_map(_decode(await _client.patch(_uri('merchants/$id'), headers: _headers(token), body: payload).timeout(_timeout))));
  }

  Future<void> deleteMerchant(String token, String id) async {
    _decode(await _client.delete(_uri('merchants/$id'), headers: _headers(token)).timeout(_timeout), ok: {204});
  }

  Future<int> mergeMerchants(String token, {required String targetId, required List<String> sourceIds}) async {
    final body = _decode(await _client.post(_uri('merchants/merge'), headers: _headers(token), body: jsonEncode({'target_id': targetId, 'source_ids': sourceIds})).timeout(_timeout));
    return (_map(body)['merged_count'] as num?)?.toInt() ?? 0;
  }

  // Rules

  Future<List<CatalogRule>> rules(String token) async {
    final all = <CatalogRule>[];
    for (var page = 1; page < 50; page++) {
      final body = _map(_decode(await _client.get(_uri('rules', {'page': '$page', 'per_page': '100'}), headers: _headers(token)).timeout(_timeout)));
      all.addAll(((body['data'] as List?) ?? const []).whereType<Map>().map((r) => CatalogRule.fromJson(r.cast<String, dynamic>())));
      if (_map(body['meta'] ?? const {})['next_page'] == null) break;
    }
    return all;
  }

  Future<CatalogRule> saveRule(String token,
      {String? id, String? name, bool active = true, DateTime? effectiveDate, required List<RuleCondition> conditions, required List<RuleAction> actions}) async {
    final payload = jsonEncode({
      'rule': {
        'name': name,
        'active': active,
        'effective_date': effectiveDate == null ? null : '${effectiveDate.year.toString().padLeft(4, '0')}-${effectiveDate.month.toString().padLeft(2, '0')}-${effectiveDate.day.toString().padLeft(2, '0')}',
        'conditions': conditions.map((c) => c.toJson()).toList(),
        'actions': actions.map((a) => a.toJson()).toList(),
      }
    });
    final res = id == null
        ? await _client.post(_uri('rules'), headers: _headers(token), body: payload).timeout(_timeout)
        : await _client.patch(_uri('rules/$id'), headers: _headers(token), body: payload).timeout(_timeout);
    return CatalogRule.fromJson(_map(_map(_decode(res, ok: {200, 201}))['data']));
  }

  Future<CatalogRule> setRuleActive(String token, String id, bool active) async {
    final res = await _client.patch(_uri('rules/$id'), headers: _headers(token), body: jsonEncode({'rule': {'active': active}})).timeout(_timeout);
    return CatalogRule.fromJson(_map(_map(_decode(res))['data']));
  }

  /// Turns the rule on and runs it over existing transactions.
  Future<void> applyRule(String token, String id) async {
    _decode(await _client.post(_uri('rules/$id/apply'), headers: _headers(token)).timeout(_timeout), ok: {200, 202});
  }

  Future<void> deleteRule(String token, String id) async {
    _decode(await _client.delete(_uri('rules/$id'), headers: _headers(token)).timeout(_timeout), ok: {204});
  }
}
