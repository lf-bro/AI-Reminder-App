/// Application-wide constants for Nova AI Reminder.
class AppConstants {
  AppConstants._();

  static const String appName = 'Nova AI Reminder';
  static const String defaultWakePhrase = 'hey nova';
  static const String defaultGeminiModel = 'gemini-3.5-flash-lite';

  static const List<String> availableGeminiModels = <String>[
    'gemini-3.5-flash-lite',
    'gemini-2.5-flash',
    'gemini-2.5-pro',
  ];

  // MethodChannel & EventChannel identifiers for LiteRT-LM Gemma 4 E2B bridge
  static const String liteRtMethodChannel =
      'com.aireminder.ai_reminder_app/litert_lm';
  static const String liteRtEventChannel =
      'com.aireminder.ai_reminder_app/litert_lm_stream';

  // Local notification channel constants
  static const String reminderChannelId = 'nova_ai_reminders';
  static const String reminderChannelName = 'AI Reminders & Alarms';
  static const String reminderChannelDescription =
      'Scheduled voice-created reminders and time-sensitive alerts.';

  // Foreground service notification constants
  static const String foregroundChannelId = 'nova_voice_listener';
  static const String foregroundChannelName = 'Hands-Free Wake Listener';
  static const String foregroundChannelDescription =
      'Keeps the low-power wake word listener active hands-free.';

  // Default recommended Gemma 4 E2B LiteRT-LM filename
  static const String defaultGemmaModelFileName = 'gemma-4-E2B-it.litertlm';
  static const String defaultGemmaModelDownloadUrl =
      'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm';
  static const String defaultGemmaModelDownloadSize = '2.6 GB';

  // Recommended minimum RAM in MB for Gemma 4 E2B quantized inference
  static const int recommendedMinRamMb = 4096;
}
