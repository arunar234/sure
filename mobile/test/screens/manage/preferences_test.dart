import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sure_mobile/screens/manage/preferences_screen.dart';
import 'package:sure_mobile/theme/sure_theme.dart';

Map<String, dynamic> prefs({int monthStart = 1, String dateFormat = '%m-%d-%Y'}) => {
      'name': 'Home', 'currency': 'USD', 'country': 'US', 'date_format': dateFormat, 'timezone': 'America/Los_Angeles',
      'month_start_day': monthStart, 'investment_contributions_as_spending': true,
      'options': {
        'date_formats': [
          {'label': 'MM-DD-YYYY', 'value': '%m-%d-%Y'},
          {'label': 'YYYY-MM-DD', 'value': '%Y-%m-%d'},
        ],
        'timezones': [{'label': '(GMT-08:00) Pacific Time', 'value': 'America/Los_Angeles'}],
      },
    };

void main() {
  testWidgets('shows preferences and saves a new month start day', (tester) async {
    final sent = <http.Request>[];
    final api = PreferencesApi(client: MockClient((r) async {
      sent.add(r);
      if (r.method == 'PATCH') return http.Response(jsonEncode(prefs(monthStart: 15)), 200);
      return http.Response(jsonEncode(prefs()), 200);
    }));
    await tester.pumpWidget(MaterialApp(theme: SureTheme.light, home: PreferencesScreen(api: api, accessTokenLoader: () async => 't')));
    await tester.pumpAndSettle();

    expect(find.text('USD'), findsOneWidget);
    expect(find.text('United States'), findsOneWidget);
    expect(find.text('1st'), findsOneWidget);

    await tester.tap(find.text('Month starts on the'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('15th'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('15th'));
    await tester.pumpAndSettle();

    final patch = sent.lastWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body), {'family_settings': {'month_start_day': '15'}});
    expect(find.text('15th'), findsOneWidget);
  });
}
