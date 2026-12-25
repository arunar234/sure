import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import 'api.dart';

/// Talking to the server from a screen: signs in, and says why when a change
/// is refused.
mixin ApiAccess<T extends StatefulWidget> on State<T> {
  /// The one to use instead of signing in, for tests.
  AuditorApi? get givenApi;

  Future<AuditorApi?> api() async {
    if (givenApi != null) return givenApi;
    final token = await context.read<AuthProvider>().getValidAccessToken();
    return token == null ? null : AuditorApi(token: token);
  }

  void say(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  /// Whether [action] went through; if not, the reason is shown.
  Future<bool> change(Future<void> Function(AuditorApi api) action, {String failure = "Couldn't save. Check your connection and try again."}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final client = await api();
      if (client == null) return false;
      await action(client);
      return true;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException && e.message != null ? e.message! : failure)));
      return false;
    }
  }
}
