import '../../../core/constants/app_constants.dart';

enum AIEngineMode {
  cloudGemini('cloud_gemini'),
  onDeviceGemma('on_device_gemma');

  const AIEngineMode(this.storageValue);
  final String storageValue;

  String get displayName => switch (this) {
        AIEngineMode.cloudGemini => 'Cloud · Gemini API',
        AIEngineMode.onDeviceGemma => 'On-Device · Gemma 4 E2B',
      };

  static AIEngineMode fromStorage(String? value) {
    return AIEngineMode.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => AIEngineMode.cloudGemini,
    );
  }
}

enum LiteRtBackend {
  gpu('GPU'),
  cpu('CPU');

  const LiteRtBackend(this.wireValue);
  final String wireValue;

  static LiteRtBackend fromStorage(String? value) {
    return LiteRtBackend.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => LiteRtBackend.gpu,
    );
  }
}

/// Persistent user configuration for AI engines, wake word, and TTS feedback.
class AppSettings {
  const AppSettings({
    required this.engineMode,
    required this.geminiModel,
    required this.hasGeminiApiKey,
    required this.wakePhrase,
    required this.alwaysOnWakeEnabled,
    required this.foregroundServiceEnabled,
    required this.wakeSensitivity,
    required this.ttsSpeechRate,
    required this.gemmaModelPath,
    required this.liteRtBackend,
    this.aiSetupCompleted = false,
  });

  factory AppSettings.defaults() => const AppSettings(
        engineMode: AIEngineMode.cloudGemini,
        geminiModel: AppConstants.defaultGeminiModel,
        hasGeminiApiKey: false,
        wakePhrase: AppConstants.defaultWakePhrase,
        alwaysOnWakeEnabled: false,
        foregroundServiceEnabled: true,
        wakeSensitivity: 0.75,
        ttsSpeechRate: 0.50,
        gemmaModelPath: null,
        liteRtBackend: LiteRtBackend.gpu,
        aiSetupCompleted: false,
      );

  final AIEngineMode engineMode;
  final String geminiModel;
  final bool hasGeminiApiKey;
  final String wakePhrase;
  final bool alwaysOnWakeEnabled;
  final bool foregroundServiceEnabled;
  final double wakeSensitivity;
  final double ttsSpeechRate;
  final String? gemmaModelPath;
  final LiteRtBackend liteRtBackend;
  final bool aiSetupCompleted;

  AppSettings copyWith({
    AIEngineMode? engineMode,
    String? geminiModel,
    bool? hasGeminiApiKey,
    String? wakePhrase,
    bool? alwaysOnWakeEnabled,
    bool? foregroundServiceEnabled,
    double? wakeSensitivity,
    double? ttsSpeechRate,
    String? gemmaModelPath,
    bool clearGemmaModelPath = false,
    LiteRtBackend? liteRtBackend,
    bool? aiSetupCompleted,
  }) {
    return AppSettings(
      engineMode: engineMode ?? this.engineMode,
      geminiModel: geminiModel ?? this.geminiModel,
      hasGeminiApiKey: hasGeminiApiKey ?? this.hasGeminiApiKey,
      wakePhrase: wakePhrase ?? this.wakePhrase,
      alwaysOnWakeEnabled: alwaysOnWakeEnabled ?? this.alwaysOnWakeEnabled,
      foregroundServiceEnabled:
          foregroundServiceEnabled ?? this.foregroundServiceEnabled,
      wakeSensitivity: wakeSensitivity ?? this.wakeSensitivity,
      ttsSpeechRate: ttsSpeechRate ?? this.ttsSpeechRate,
      gemmaModelPath: clearGemmaModelPath
          ? null
          : (gemmaModelPath ?? this.gemmaModelPath),
      liteRtBackend: liteRtBackend ?? this.liteRtBackend,
      aiSetupCompleted: aiSetupCompleted ?? this.aiSetupCompleted,
    );
  }
}
