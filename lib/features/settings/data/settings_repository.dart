import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../domain/app_settings.dart';

class SettingsRepository {
  SettingsRepository({SecureStorageService? secureStorage})
      : _secureStorage = secureStorage ?? SecureStorageService();

  final SecureStorageService _secureStorage;

  static const String _kEngineMode = 'settings_engine_mode';
  static const String _kGeminiModel = 'settings_gemini_model';
  static const String _kModelMigrated35 = 'settings_model_migrated_35_flash_lite';
  static const String _kWakePhrase = 'settings_wake_phrase';
  static const String _kAlwaysOnWake = 'settings_always_on_wake';
  static const String _kForegroundService = 'settings_foreground_service';
  static const String _kWakeSensitivity = 'settings_wake_sensitivity';
  static const String _kTtsSpeechRate = 'settings_tts_speech_rate';
  static const String _kGemmaModelPath = 'settings_gemma_model_path';
  static const String _kLiteRtBackend = 'settings_litert_backend';
  static const String _kAiSetupCompleted = 'settings_ai_setup_completed';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final apiKey = await _secureStorage.getGeminiApiKey();

    var geminiModel =
        prefs.getString(_kGeminiModel) ?? AppConstants.defaultGeminiModel;
    final migrated = prefs.getBool(_kModelMigrated35) ?? false;
    if (!migrated) {
      if (geminiModel == 'gemini-2.5-flash' ||
          geminiModel == 'gemini-2.0-flash') {
        geminiModel = AppConstants.defaultGeminiModel;
        await prefs.setString(_kGeminiModel, geminiModel);
      }
      await prefs.setBool(_kModelMigrated35, true);
    }

    final engineMode = AIEngineMode.fromStorage(prefs.getString(_kEngineMode));
    final gemmaModelPath = prefs.getString(_kGemmaModelPath);
    final hasApiKey = apiKey != null && apiKey.isNotEmpty;
    final savedSetupCompleted = prefs.getBool(_kAiSetupCompleted);
    final setupCompleted = savedSetupCompleted ??
        (hasApiKey ||
            (engineMode == AIEngineMode.onDeviceGemma &&
                gemmaModelPath != null));
    if (savedSetupCompleted == null && setupCompleted) {
      await prefs.setBool(_kAiSetupCompleted, true);
    }

    return AppSettings(
      engineMode: engineMode,
      geminiModel: geminiModel,
      hasGeminiApiKey: hasApiKey,
      wakePhrase:
          prefs.getString(_kWakePhrase) ?? AppConstants.defaultWakePhrase,
      alwaysOnWakeEnabled: prefs.getBool(_kAlwaysOnWake) ?? false,
      foregroundServiceEnabled: prefs.getBool(_kForegroundService) ?? true,
      wakeSensitivity: prefs.getDouble(_kWakeSensitivity) ?? 0.75,
      ttsSpeechRate: prefs.getDouble(_kTtsSpeechRate) ?? 0.50,
      gemmaModelPath: gemmaModelPath,
      liteRtBackend: LiteRtBackend.fromStorage(prefs.getString(_kLiteRtBackend)),
      aiSetupCompleted: setupCompleted,
    );
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEngineMode, settings.engineMode.storageValue);
    await prefs.setString(_kGeminiModel, settings.geminiModel);
    await prefs.setString(_kWakePhrase, settings.wakePhrase);
    await prefs.setBool(_kAlwaysOnWake, settings.alwaysOnWakeEnabled);
    await prefs.setBool(
      _kForegroundService,
      settings.foregroundServiceEnabled,
    );
    await prefs.setDouble(_kWakeSensitivity, settings.wakeSensitivity);
    await prefs.setDouble(_kTtsSpeechRate, settings.ttsSpeechRate);
    await prefs.setString(_kLiteRtBackend, settings.liteRtBackend.wireValue);
    await prefs.setBool(_kAiSetupCompleted, settings.aiSetupCompleted);

    if (settings.gemmaModelPath != null &&
        settings.gemmaModelPath!.isNotEmpty) {
      await prefs.setString(_kGemmaModelPath, settings.gemmaModelPath!);
    } else {
      await prefs.remove(_kGemmaModelPath);
    }
  }

  Future<String?> getGeminiApiKey() => _secureStorage.getGeminiApiKey();

  Future<void> saveGeminiApiKey(String apiKey) =>
      _secureStorage.saveGeminiApiKey(apiKey);

  Future<void> deleteGeminiApiKey() => _secureStorage.deleteGeminiApiKey();
}
