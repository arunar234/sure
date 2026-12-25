import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../services/biometric_service.dart';
import '../services/preferences_service.dart';
import 'biometric_lock_screen.dart';

/// The Face ID lock and the app switcher cover. Sits above the Navigator, so
/// it hides whatever screen or sheet is open, including one a notification
/// opened.
class AppLock extends StatefulWidget {
  const AppLock({super.key, required this.child, required this.navigator, this.lockEnabled});
  final Widget child;
  final GlobalKey<NavigatorState> navigator;

  /// Whether this phone should lock; replaced in tests.
  @visibleForTesting
  final Future<bool> Function()? lockEnabled;

  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
  bool _locked = false;
  bool _obscured = false;
  DateTime? _backgroundedAt;
  bool _launchChecked = false;
  bool _launchPending = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.inactive) {
      // Hide balances in the app switcher snapshot.
      if (mounted) setState(() => _obscured = true);
    } else if (state == AppLifecycleState.resumed) {
      _lockIfAwayTooLong();
    }
  }

  /// Face ID again only after the app spent longer in the background than the
  /// chosen grace period (Settings › Require Face ID). The cover stays up
  /// until that's decided, so balances never flash.
  Future<void> _lockIfAwayTooLong() async {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since != null) {
      final grace = await PreferencesService.instance.getLockGraceSeconds();
      if (DateTime.now().difference(since).inSeconds >= grace) await _lockIfEnabled();
    }
    // The lock screen (if any) auto-triggers Face ID itself.
    if (mounted) setState(() => _obscured = false);
  }

  Future<bool> _enabled() async => await PreferencesService.instance.getBiometricEnabled() && await BiometricService.instance.isDeviceSupported();

  Future<void> _lockIfEnabled() async {
    if (!context.read<AuthProvider>().isAuthenticated) return;
    final enabled = await (widget.lockEnabled ?? _enabled)();
    if (enabled && mounted) setState(() => _locked = true);
  }

  /// Locks once on a cold start, like returning from the background does.
  /// The content stays covered until the check finishes so it never flashes.
  void _lockOnLaunch() {
    if (_launchChecked) return;
    _launchChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _lockIfEnabled();
      if (mounted) setState(() => _launchPending = false);
    });
  }

  Future<void> _logout() async {
    // Close what was open under the lock before showing the sign-in screen.
    widget.navigator.currentState?.popUntil((route) => route.isFirst);
    await context.read<AuthProvider>().logout();
    if (mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final signedIn = !auth.isInitializing && auth.isAuthenticated;
    if (signedIn) {
      _lockOnLaunch();
    } else if (_locked) {
      // Clear stale lock state so it doesn't flash on the next login.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _locked = false);
      });
    }
    final locked = signedIn && _locked;
    final covered = locked || (signedIn && (_obscured || _launchPending));

    return Stack(fit: StackFit.expand, children: [
      // VoiceOver and the keyboard can't reach what's covered either.
      ExcludeSemantics(excluding: covered, child: ExcludeFocus(excluding: covered, child: widget.child)),
      if (locked)
        BiometricLockScreen(onUnlocked: () => setState(() => _locked = false), onLogout: _logout)
      else if (covered)
        const _PrivacyCover(),
    ]);
  }
}

/// Plain cover shown while the app is inactive (app switcher) or while the
/// launch lock check runs, so balances never appear in snapshots.
class _PrivacyCover extends StatelessWidget {
  const _PrivacyCover();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFF0A3338),
      child: Center(child: Icon(Icons.lock_outline, size: 40, color: Colors.white)),
    );
  }
}
