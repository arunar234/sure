import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sure_mobile/l10n/app_localizations.dart';
import 'package:sure_mobile/providers/auth_provider.dart';
import 'package:sure_mobile/screens/app_lock.dart';
import 'package:sure_mobile/screens/biometric_lock_screen.dart';

class _Auth extends AuthProvider {
  bool signedIn = true;
  @override
  bool get isInitializing => false;
  @override
  bool get isAuthenticated => signedIn;
  @override
  Future<void> logout() async {
    signedIn = false;
    notifyListeners();
  }
}

void main() {
  setUp(() {
    // Lock as soon as the app leaves the screen.
    SharedPreferences.setMockInitialValues({'biometric_lock_grace_seconds': 0});
  });

  Future<void> open(WidgetTester tester, _Auth auth, bool Function() locks) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => AppLock(navigator: navigator, lockEnabled: () async => locks(), child: child!),
        home: const Scaffold(body: Text('Home')),
      ),
    ));
    await tester.pumpAndSettle();
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Balance 1,234'))));
    await tester.pumpAndSettle();
  }

  void leaveAndReturn(WidgetTester tester) {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  testWidgets('the lock covers an open screen, not just Home', (tester) async {
    var locks = false;
    final auth = _Auth();
    await open(tester, auth, () => locks);
    expect(find.text('Balance 1,234').hitTestable(), findsOneWidget);
    expect(find.semantics.byLabel('Balance 1,234'), findsOne);

    locks = true;
    leaveAndReturn(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BiometricLockScreen), findsOneWidget);
    expect(find.text('Balance 1,234').hitTestable(), findsNothing);
    expect(find.semantics.byLabel('Balance 1,234'), findsNothing, reason: 'VoiceOver must not read it either');
  });

  testWidgets('the app switcher cover hides an open screen', (tester) async {
    await open(tester, _Auth(), () => false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('Balance 1,234').hitTestable(), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Balance 1,234').hitTestable(), findsOneWidget);
  });

  testWidgets('signing out from the lock closes what was open', (tester) async {
    var locks = false;
    await open(tester, _Auth(), () => locks);
    locks = true;
    leaveAndReturn(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(find.byType(BiometricLockScreen), findsNothing);
    expect(find.text('Balance 1,234'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });
}
