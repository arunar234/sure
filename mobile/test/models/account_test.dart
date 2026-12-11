import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/models/account.dart';

void main() {
  Map<String, dynamic> json(Object? flag) => {
        'id': 'a1',
        'name': 'AMAZON RSU',
        'balance': r'$50,000.00',
        'currency': 'USD',
        'classification': 'asset',
        'account_type': 'investment',
        if (flag != null) 'exclude_from_net_worth': flag,
      };

  test('reads the exclude-from-net-worth flag from the API and the offline cache', () {
    expect(Account.fromJson(json(true)).excludeFromNetWorth, isTrue);
    expect(Account.fromJson(json(1)).excludeFromNetWorth, isTrue); // sqflite stores 0/1
    expect(Account.fromJson(json(false)).excludeFromNetWorth, isFalse);
    expect(Account.fromJson(json(null)).excludeFromNetWorth, isFalse); // older servers
  });
}
