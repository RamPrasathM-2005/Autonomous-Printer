import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/services/session_store.dart';

class FailingStorage extends FlutterSecureStorage {
  const FailingStorage();
  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw StateError('Keystore unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'student_auth_access_token';
  const guest = 'customer-session:https://nec.edu.in/achuppori';
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await SessionStore.useStorageForTesting(const FlutterSecureStorage());
    SharedPreferences.setMockInitialValues({});
  });
  test('migrates tokens and guest capability, preserves orders, removes native admin', () async {
    SharedPreferences.setMockInitialValues({
      key: 'student',
      guest: 'guest',
      'admin_access_token': 'old-admin',
      'admin_refresh_token': 'old-refresh',
      'pending-order:origin': 'order-reference',
      'some_boolean': true,
    });
    await SessionStore.init();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(key), isFalse);
    expect(prefs.containsKey(guest), isFalse);
    expect(prefs.containsKey('admin_access_token'), isFalse);
    expect(await const FlutterSecureStorage().read(key: key), 'student');
    expect(SessionStore.read(guest), 'guest');
    expect(SessionStore.read('pending-order:origin'), 'order-reference');
    await SessionStore.init();
    expect(SessionStore.read(key), 'student');
  });
  test('encrypted value wins over interrupted migration plaintext', () async {
    FlutterSecureStorage.setMockInitialValues({key: 'new'});
    SharedPreferences.setMockInitialValues({key: 'old'});
    await SessionStore.init();
    expect(SessionStore.read(key), 'new');
    expect((await SharedPreferences.getInstance()).containsKey(key), isFalse);
  });
  test(
    'failed migration does not delete the only recoverable copy or expose it',
    () async {
      SharedPreferences.setMockInitialValues({key: 'old'});
      await SessionStore.useStorageForTesting(const FailingStorage());
      await expectLater(SessionStore.init(), throwsStateError);
      expect(SessionStore.read(key), isNull);
      expect((await SharedPreferences.getInstance()).getString(key), 'old');
    },
  );
  test('new write fails closed and never falls back to preferences', () async {
    await SessionStore.init();
    await SessionStore.useStorageForTesting(const FailingStorage());
    await expectLater(SessionStore.write(key, 'secret'), throwsStateError);
    expect(SessionStore.read(key), isNull);
    expect((await SharedPreferences.getInstance()).containsKey(key), isFalse);
  });
  test('queued write followed by logout stays deleted after restart', () async {
    await SessionStore.init();
    final write = SessionStore.write(key, 'refresh-result');
    final clear = SessionStore.clear(key);
    await Future.wait([write, clear]);
    await SessionStore.init();
    expect(SessionStore.read(key), isNull);
    expect(await const FlutterSecureStorage().read(key: key), isNull);
  });
}
