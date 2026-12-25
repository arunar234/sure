import '../utils/json_parsing.dart';

/// A credit card's current bill, as its bank reports it.
class CardBill {
  const CardBill({
    this.known = false,
    this.statementBalance,
    this.statementRemaining,
    this.statementDate,
    this.minimumPayment,
    this.dueDate,
    this.apr,
    this.lastPaymentAmount,
    this.lastPaymentDate,
    this.overdue = false,
    this.creditLimit,
  });

  /// The bank shares the bill, not only the credit limit.
  final bool known;
  final double? statementBalance;

  /// The statement less a payment made since it closed.
  final double? statementRemaining;
  final DateTime? statementDate;
  final double? minimumPayment;
  final DateTime? dueDate;
  final double? apr;
  final double? lastPaymentAmount;
  final DateTime? lastPaymentDate;
  final bool overdue;
  final double? creditLimit;

  bool get paid => statementRemaining != null && statementRemaining! <= 0;

  /// Whole days until the payment is due; negative once it has passed.
  int? daysUntilDue([DateTime? now]) {
    if (dueDate == null) return null;
    final n = now ?? DateTime.now();
    return DateTime.utc(dueDate!.year, dueDate!.month, dueDate!.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  }

  static CardBill? fromJson(dynamic json) {
    if (json is! Map) return null;
    double? n(String k) => (json[k] as num?)?.toDouble();
    DateTime? d(String k) => DateTime.tryParse(json[k]?.toString() ?? '');
    return CardBill(
      known: json['bill_known'] == true,
      statementBalance: n('statement_balance'),
      statementRemaining: n('statement_remaining'),
      statementDate: d('statement_date'),
      minimumPayment: n('minimum_payment'),
      dueDate: d('due_date'),
      apr: n('apr'),
      lastPaymentAmount: n('last_payment_amount'),
      lastPaymentDate: d('last_payment_date'),
      overdue: json['overdue'] == true,
      creditLimit: n('credit_limit'),
    );
  }
}

class Account {
  final String id;
  final String name;
  final String balance;
  final int? balanceCents;
  final String? cashBalance;
  final int? cashBalanceCents;
  final String currency;
  final String? classification;
  final String accountType;
  final String? subtype;
  final String? status;

  /// Listed, but left out of net worth (e.g. unvested RSUs).
  final bool excludeFromNetWorth;

  // Account settings fields (from the API; not kept in the offline cache).
  final bool excludeFromReports;
  final bool linked;
  final String? providerName;
  final bool syncing;
  final DateTime? lastSyncedAt;

  /// Plaid's last 4 digits and available balance/credit, when linked via Plaid.
  final String? mask;
  final double? availableBalance;

  /// Bill details for a credit card, when known.
  final CardBill? card;

  bool get isActive => status == null || status == 'active';
  final String? institutionName;
  final String? institutionDomain;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Account({
    required this.id,
    required this.name,
    required this.balance,
    this.balanceCents,
    this.cashBalance,
    this.cashBalanceCents,
    required this.currency,
    this.classification,
    required this.accountType,
    this.subtype,
    this.status,
    this.excludeFromNetWorth = false,
    this.excludeFromReports = false,
    this.linked = false,
    this.providerName,
    this.syncing = false,
    this.lastSyncedAt,
    this.mask,
    this.availableBalance,
    this.card,
    this.institutionName,
    this.institutionDomain,
    this.createdAt,
    this.updatedAt,
  });

  factory Account.fromJson(Map<String, dynamic> json) {
    return Account(
      id: json['id'].toString(),
      name: JsonParsing.parseRequiredString(json['name'], 'account name'),
      balance: JsonParsing.parseRequiredString(
        json['balance'],
        'account balance',
      ),
      balanceCents: JsonParsing.parseInt(json['balance_cents']),
      cashBalance: JsonParsing.parseString(json['cash_balance']),
      cashBalanceCents: JsonParsing.parseInt(json['cash_balance_cents']),
      currency: JsonParsing.parseRequiredString(
        json['currency'],
        'account currency',
      ),
      classification: JsonParsing.parseString(json['classification']),
      accountType: JsonParsing.parseRequiredString(
        json['account_type'],
        'account type',
      ),
      subtype: JsonParsing.parseString(json['subtype']),
      status: JsonParsing.parseString(json['status']),
      excludeFromNetWorth: json['exclude_from_net_worth'] == true || json['exclude_from_net_worth'] == 1,
      excludeFromReports: json['exclude_from_reports'] == true,
      linked: json['linked'] == true,
      providerName: JsonParsing.parseString(json['provider_name']),
      syncing: json['syncing'] == true,
      lastSyncedAt: JsonParsing.parseDateTime(json['last_synced_at']),
      mask: JsonParsing.parseString(json['mask']),
      availableBalance: (json['available_balance'] as num?)?.toDouble(),
      card: CardBill.fromJson(json['card']),
      institutionName: JsonParsing.parseString(json['institution_name']),
      institutionDomain: JsonParsing.parseString(json['institution_domain']),
      createdAt: JsonParsing.parseDateTime(json['created_at']),
      updatedAt: JsonParsing.parseDateTime(json['updated_at']),
    );
  }

  bool get isAsset => classification == 'asset';
  bool get isLiability => classification == 'liability';

  double get balanceAsDouble {
    try {
      // Remove commas and any other non-numeric characters except dots and minus signs
      final cleanedBalance = balance.replaceAll(RegExp(r'[^\d.-]'), '');
      return double.parse(cleanedBalance);
    } catch (e) {
      return 0.0;
    }
  }

  String get displayAccountType {
    switch (accountType) {
      case 'depository':
        return 'Bank Account';
      case 'credit_card':
        return 'Credit Card';
      case 'investment':
        return 'Investment';
      case 'loan':
        return 'Loan';
      case 'property':
        return 'Property';
      case 'vehicle':
        return 'Vehicle';
      case 'crypto':
        return 'Crypto';
      case 'other_asset':
        return 'Other Asset';
      case 'other_liability':
        return 'Other Liability';
      default:
        return accountType;
    }
  }
}
