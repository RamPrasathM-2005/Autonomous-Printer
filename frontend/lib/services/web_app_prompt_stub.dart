class WebAppPromptService {
  static bool hasSeenPromptThisSession() => true;
  static void markPromptSeenThisSession() {}
  static Future<bool> hasInstalledApp() async => false;
}

