import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/api_client.dart';
import 'current_user.dart';

/// Logged-in state. `user == null` means signed out; `restoring` is true while the saved token is checked at startup.
class SessionState {
  const SessionState({this.token, this.user, this.restoring = false});

  final String? token;
  final CurrentUser? user;
  final bool restoring;

  bool get isLoggedIn => user != null;
}

const _tokenKey = 'access_token';

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(SessionNotifier.new);

final apiProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    tokenReader: () => ref.read(sessionProvider).token,
    onUnauthorized: () => ref.read(sessionProvider.notifier).clear(),
  );
});

class SessionNotifier extends Notifier<SessionState> {
  final _storage = const FlutterSecureStorage();

  @override
  SessionState build() {
    Future.microtask(_restore);
    return const SessionState(restoring: true);
  }

  ApiClient get _api => ref.read(apiProvider);

  Future<void> _restore() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null) {
      state = const SessionState();
      return;
    }
    state = SessionState(token: token, restoring: true);
    try {
      final data = await _api.get('/api/auth/me');
      state = SessionState(token: token, user: CurrentUser.fromJson(data as Map<String, dynamic>));
    } catch (_) {
      await clear();
    }
  }

  Future<void> login(String identifier, String password) async {
    final data = await _api.post('/api/auth/login', body: {'identifier': identifier, 'password': password});
    await _applyAuthResponse(data as Map<String, dynamic>);
  }

  /// Changing the password signs out every other device; the returned token keeps this one signed in.
  Future<void> changePassword(String currentPassword, String newPassword) async {
    final data = await _api.put('/api/auth/me/password',
        body: {'currentPassword': currentPassword, 'newPassword': newPassword});
    await _applyAuthResponse(data as Map<String, dynamic>);
  }

  void updateUser(CurrentUser user) {
    state = SessionState(token: state.token, user: user);
  }

  Future<void> logout() async {
    try {
      await _api.post('/api/auth/logout');
    } catch (_) {}
    await clear();
  }

  Future<void> clear() async {
    await _storage.delete(key: _tokenKey);
    state = const SessionState();
  }

  Future<void> _applyAuthResponse(Map<String, dynamic> data) async {
    final token = data['accessToken'] as String;
    await _storage.write(key: _tokenKey, value: token);
    state = SessionState(token: token, user: CurrentUser.fromJson(data['user'] as Map<String, dynamic>));
  }
}
