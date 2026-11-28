import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Native credentials use secure storage. Browsers persist only cookie references.
class SessionStore {
  static SharedPreferences? _prefs;
  static final Map<String, String> _cache = {};
  static FlutterSecureStorage _secure = const FlutterSecureStorage();

  @visibleForTesting
  static Future<void> useStorageForTesting(FlutterSecureStorage storage) async {
    await _pending;
    _secure = storage;
    _cache.clear();
  }

  static Future<void> _pending = Future.value();

  static bool isCredential(String key) =>
      key == 'student_auth_access_token' ||
      key == 'student_auth_refresh_token' ||
      key == 'admin_access_token' ||
      key == 'admin_refresh_token' ||
      key.startsWith('customer-session:');

  static Future<void> _serialize(Future<void> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.catchError((Object _) {});
    return result;
  }

  static Future<void> init([SharedPreferences? prefs]) async {
    await _pending;
    _cache.clear();
    _prefs = prefs ?? await SharedPreferences.getInstance();
    if (!kIsWeb) {
      // The native app has no administrator login; remove legacy credentials.
      for (final key in [
        'admin_access_token',
        'admin_refresh_token',
        'admin_origin',
      ]) {
        await _secure.delete(key: key);
        if (!await _prefs!.remove(key)) {
          throw StateError('Legacy administrator credential removal failed.');
        }
      }
      final secured = await _secure.readAll();
      for (final key in _prefs!.getKeys().where(isCredential)) {
        final value = secured[key] ?? _prefs!.getString(key);
        if (value == null) continue;
        await _secure.write(key: key, value: value);
        if (await _secure.read(key: key) != value) {
          throw StateError('Credential migration could not be verified.');
        }
        if (!await _prefs!.remove(key)) {
          throw StateError('Legacy credential removal failed.');
        }
        secured[key] = value;
      }
      _cache.addAll(
        Map.fromEntries(secured.entries.where((e) => isCredential(e.key))),
      );
    }
    for (final key in _prefs!.getKeys()) {
      if (!kIsWeb && isCredential(key)) continue;
      final value = _prefs!.get(key);
      if (kIsWeb &&
          isCredential(key) &&
          !key.startsWith('customer-session:') &&
          value is String &&
          !value.startsWith('browser-')) {
        await _prefs!.remove(key);
        continue;
      }
      if (value is String) _cache[key] = value;
    }
  }

  static String? read(String key) =>
      _cache[key] ??
      ((!kIsWeb && isCredential(key)) ? null : _prefs?.getString(key));

  static Future<void> write(String key, String value) {
    _cache[key] = value;
    if (kIsWeb || !isCredential(key)) {
      return _writePreference(key, value);
    }
    return _serialize(() async {
      try {
        await _secure.write(key: key, value: value);
        if (_prefs != null && !await _prefs!.remove(key)) {
          throw StateError('Legacy credential removal failed.');
        }
      } catch (_) {
        if (_cache[key] == value) _cache.remove(key);
        rethrow;
      }
    });
  }

  static Future<void> clear(String key) {
    _cache.remove(key);
    if (kIsWeb || !isCredential(key)) {
      return _removePreference(key);
    }
    return _serialize(() async {
      await _secure.delete(key: key);
      if (_prefs != null && !await _prefs!.remove(key)) {
        throw StateError('Legacy credential removal failed.');
      }
    });
  }

  static Future<void> _writePreference(String key, String value) async {
    await _prefs?.setString(key, value);
  }

  static Future<void> _removePreference(String key) async {
    await _prefs?.remove(key);
  }
}

String? readSessionValue(String key) => SessionStore.read(key);
Future<void> writeSessionValue(String key, String value) =>
    SessionStore.write(key, value);
Future<void> clearSessionValue(String key) => SessionStore.clear(key);
