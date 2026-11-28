import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('navigator.getInstalledRelatedApps')
external JSPromise<JSArray<_RelatedApp>> _installedApps();

extension type _RelatedApp(JSObject object) implements JSObject {
  external String? get id;
  external String? get platform;
}

class WebAppPromptService {
  static bool get isAndroidBrowser =>
      web.window.navigator.userAgent.toLowerCase().contains('android');

  // Explicit user action supports sideloads without installed-app detection.
  // https://developer.chrome.com/docs/android/intents
  static bool openAndroidApp() {
    if (!isAndroidBrowser) return false;
    const fallback = 'https://nec.edu.in/achuppori/';
    web.window.location.href =
        'intent://nec.edu.in/achuppori/#Intent;scheme=https;package=com.autonomous.printer.frontend;S.browser_fallback_url=${Uri.encodeComponent(fallback)};end';
    return true;
  }

  static const String _kStorageKey = 'achuppori_app_prompt_seen';

  static bool hasSeenPromptThisSession() {
    try {
      return web.window.sessionStorage.getItem(_kStorageKey) == 'true';
    } catch (_) {
      return false;
    }
  }

  static void markPromptSeenThisSession() {
    try {
      web.window.sessionStorage.setItem(_kStorageKey, 'true');
    } catch (_) {}
  }

  static Future<bool> hasInstalledApp() async {
    try {
      final apps = await _installedApps().toDart.timeout(
        const Duration(seconds: 2),
      );
      return apps.toDart.any(
        (app) =>
            app.platform == 'play' &&
            app.id == 'com.autonomous.printer.frontend',
      );
    } catch (_) {
      return false;
    }
  }
}
