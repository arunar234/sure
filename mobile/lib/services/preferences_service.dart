import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PreferencesService {
  static const _groupByTypeKey = 'dashboard_group_by_type';
  static const _biometricEnabledKey = 'biometric_enabled';
  static const _showCategoryFilterKey = 'dashboard_show_category_filter';
  static const _themeModeKey = 'theme_mode';
  static const _moneyHiddenKey = 'privacy_money_hidden';

  static PreferencesService? _instance;
  SharedPreferences? _prefs;

  PreferencesService._();

  static PreferencesService get instance {
    _instance ??= PreferencesService._();
    return _instance!;
  }

  /// Drops the cached instance (and its cached [SharedPreferences]) so tests
  /// can re-read values from freshly mocked storage. Test-only.
  @visibleForTesting
  static void resetForTest() {
    _instance = null;
  }

  Future<SharedPreferences> get _preferences async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  Future<bool> getGroupByType() async {
    final prefs = await _preferences;
    return prefs.getBool(_groupByTypeKey) ?? true;
  }

  Future<void> setGroupByType(bool value) async {
    final prefs = await _preferences;
    await prefs.setBool(_groupByTypeKey, value);
  }

  static const _lockGraceKey = 'biometric_lock_grace_seconds';

  /// How long the app can be in the background before Face ID is asked
  /// again. 0 = every time.
  Future<int> getLockGraceSeconds() async {
    final prefs = await _preferences;
    return prefs.getInt(_lockGraceKey) ?? 300;
  }

  Future<void> setLockGraceSeconds(int seconds) async {
    final prefs = await _preferences;
    await prefs.setInt(_lockGraceKey, seconds);
  }

  Future<bool> getBiometricEnabled() async {
    final prefs = await _preferences;
    // On by default: this app holds finance data. Callers still check the
    // device has Face ID / Touch ID before locking.
    return prefs.getBool(_biometricEnabledKey) ?? true;
  }

  Future<void> setBiometricEnabled(bool value) async {
    final prefs = await _preferences;
    await prefs.setBool(_biometricEnabledKey, value);
  }

  Future<bool> getShowCategoryFilter() async {
    final prefs = await _preferences;
    return prefs.getBool(_showCategoryFilterKey) ?? false;
  }

  Future<void> setShowCategoryFilter(bool value) async {
    final prefs = await _preferences;
    await prefs.setBool(_showCategoryFilterKey, value);
  }

  /// Whether money values are masked app-wide ("privacy mode"). Default false.
  Future<bool> getMoneyHidden() async {
    final prefs = await _preferences;
    return prefs.getBool(_moneyHiddenKey) ?? false;
  }

  Future<void> setMoneyHidden(bool value) async {
    final prefs = await _preferences;
    await prefs.setBool(_moneyHiddenKey, value);
  }

  /// Returns 'light', 'dark', or 'system' (default).
  Future<String> getThemeMode() async {
    final prefs = await _preferences;
    return prefs.getString(_themeModeKey) ?? 'system';
  }

  Future<void> setThemeMode(String mode) async {
    final prefs = await _preferences;
    await prefs.setString(_themeModeKey, mode);
  }
}
