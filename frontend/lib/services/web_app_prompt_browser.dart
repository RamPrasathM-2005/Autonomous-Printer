import 'package:web/web.dart' as web;

class WebAppPromptService {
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

  static bool isMobileBrowser() {
    try {
      final ua = web.window.navigator.userAgent.toLowerCase();
      return ua.contains('android') ||
          ua.contains('iphone') ||
          ua.contains('ipad') ||
          ua.contains('ipod') ||
          ua.contains('mobile');
    } catch (_) {
      return false;
    }
  }
}

