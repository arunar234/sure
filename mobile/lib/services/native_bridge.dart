import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone's own features (ios/Runner/DevicePlugin.swift): camera and
/// photos, the share sheet, notifications and the Home Screen widget.
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _channel = MethodChannel('auditor/device');
  static bool get isSupported => !kIsWeb && Platform.isIOS;

  /// A photo or PDF as a file path; null if cancelled. [source] is camera,
  /// photos or files.
  Future<String?> pickFile(String source) => _channel.invokeMethod<String>('pickFile', {'source': source});

  Future<void> share(String path) => _channel.invokeMethod('share', {'path': path});

  /// Asks to send notifications; the token to register with the server.
  /// Throws a [PlatformException] with a message to show.
  Future<({String token, String environment})?> enablePush() async {
    final r = await _channel.invokeMapMethod<String, dynamic>('enablePush');
    return r == null ? null : (token: r['token'].toString(), environment: r['environment'].toString());
  }

  Future<void> setBadge(int count) async {
    if (isSupported) await _channel.invokeMethod('setBadge', {'count': count});
  }

  Future<void> saveWidget(Map<String, dynamic> snapshot) async {
    if (isSupported) await _channel.invokeMethod('saveWidget', {'json': jsonEncode(snapshot)});
  }

  /// Calls [open] for a tapped notification, including one that launched the app.
  Future<void> onAlertTapped(void Function(Map<String, String> data) open) async {
    if (!isSupported) return;
    Map<String, String> clean(dynamic v) => v is Map ? {for (final e in v.entries) e.key.toString(): e.value.toString()} : const {};
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'openAlert') return null;
      open(clean(call.arguments));
      return true;
    });
    final launch = clean(await _channel.invokeMethod('launchAlert'));
    if (launch.isNotEmpty) open(launch);
  }
}
