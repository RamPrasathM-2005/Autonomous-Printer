class WebAppPromptService {
  static bool get isAndroidBrowser => false;
  static bool openAndroidApp() => false;
  static bool hasSeenPromptThisSession() => true;
  static void markPromptSeenThisSession() {}
  static Future<bool> hasInstalledApp() async => false;
}
