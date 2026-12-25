import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../v2/api.dart';
import 'native_bridge.dart';

/// Registers this phone for the server's alerts.
class PushService {
  PushService({this.bridge});
  static final PushService instance = PushService();

  static const _idKey = 'push_subscription_id';
  static const _deviceKey = 'push_device_key';
  static const _storage = FlutterSecureStorage();

  /// Asks the phone for its token; replaced in tests.
  final Future<({String token, String environment})?> Function()? bridge;

  Future<bool> isOn() async => (await SharedPreferences.getInstance()).getString(_idKey) != null;

  /// Asks for permission and registers. Throws a PlatformException or an
  /// [ApiException] with the reason if it can't.
  Future<bool> enable(AuditorApi api) async {
    final phone = await (bridge ?? NativeBridge.instance.enablePush)();
    if (phone == null) return false;
    final id = await api.registerPush(token: phone.token, environment: phone.environment, deviceKey: await _key());
    await (await SharedPreferences.getInstance()).setString(_idKey, id);
    return true;
  }

  /// iOS can change the token, and the server forgets phones it hasn't heard
  /// from in 90 days, so say hello each time the app starts.
  Future<void> refresh(AuditorApi api) async {
    if (!NativeBridge.isSupported || !await isOn()) return;
    try {
      await enable(api);
    } catch (_) {}
  }

  Future<void> disable(AuditorApi api) async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_idKey);
    if (id == null) return;
    try {
      await api.unregisterPush(id);
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
    await prefs.remove(_idKey);
  }

  /// Proves to the server that this is the same phone if someone else signs in.
  Future<String> _key() async {
    final saved = await _storage.read(key: _deviceKey);
    if (saved != null) return saved;
    final random = Random.secure();
    final key = List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await _storage.write(key: _deviceKey, value: key);
    return key;
  }
}
