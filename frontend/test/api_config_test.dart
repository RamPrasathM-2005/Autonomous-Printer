import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/api_config.dart';

void main() {
  test('runtime config remains under the deployed application path', () {
    expect(
      ApiConfig.runtimeConfigUri('https://nec.edu.in/achuppori/api/').toString(),
      'https://nec.edu.in/achuppori/env.json',
    );
  });

  test('root development deployments retain their runtime config path', () {
    expect(ApiConfig.runtimeConfigUri('http://localhost:3000/').toString(),
        'http://localhost:3000/env.json');
  });
}
