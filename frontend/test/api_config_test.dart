import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/api_config.dart';

void main() {
  test('runtime config remains under the deployed application path', () {
    expect(
      ApiConfig.runtimeConfigUri('https://nec.edu.in/achuppori/api/').toString(),
      'https://nec.edu.in/achuppori/env.json',
    );
  });

  test('APK link changes with each packaged release', () {
    ApiConfig.backendUrl = 'https://nec.edu.in/achuppori';
    const plain = 'https://nec.edu.in/achuppori/downloads/achuppori.apk';
    // Run once plainly and once with --dart-define=APP_RELEASE=release-20261204-r1.
    expect(
      ApiConfig.apkDownloadUrl,
      kAppRelease.isEmpty ? plain : '$plain?v=$kAppRelease',
    );
  });

  test('root development deployments retain their runtime config path', () {
    expect(ApiConfig.runtimeConfigUri('http://localhost:3000/').toString(),
        'http://localhost:3000/env.json');
  });
}
