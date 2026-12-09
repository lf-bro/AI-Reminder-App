import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/storage/secure_storage_service.dart';
import '../data/settings_repository.dart';
import '../domain/app_settings.dart';

final secureStorageServiceProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(
    secureStorage: ref.watch(secureStorageServiceProvider),
  ),
);

class SettingsNotifier extends StateNotifier<AsyncValue<AppSettings>> {
  SettingsNotifier(this._repository) : super(const AsyncValue.loading()) {
    load();
  }

  final SettingsRepository _repository;

  Future<void> load() async {
    try {
      final loaded = await _repository.load();
      state = AsyncValue.data(loaded);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> updateSettings(AppSettings Function(AppSettings current) transform) async {
    final current = state.value ?? AppSettings.defaults();
    final next = transform(current);
    state = AsyncValue.data(next);
    await _repository.save(next);
  }

  Future<void> setEngineMode(AIEngineMode mode) async {
    await updateSettings((s) => s.copyWith(engineMode: mode));
  }

  Future<void> setGeminiModel(String model) async {
    await updateSettings((s) => s.copyWith(geminiModel: model));
  }

  Future<void> saveGeminiApiKey(String apiKey) async {
    await _repository.saveGeminiApiKey(apiKey);
    final hasKey = apiKey.trim().isNotEmpty;
    await updateSettings((s) => s.copyWith(hasGeminiApiKey: hasKey));
  }

  Future<void> setWakePhrase(String phrase) async {
    final normalized = phrase.trim().toLowerCase();
    if (normalized.isEmpty) return;
    await updateSettings((s) => s.copyWith(wakePhrase: normalized));
  }

  Future<void> setAlwaysOnWake(bool enabled) async {
    await updateSettings((s) => s.copyWith(alwaysOnWakeEnabled: enabled));
  }

  Future<void> setForegroundService(bool enabled) async {
    await updateSettings((s) => s.copyWith(foregroundServiceEnabled: enabled));
  }

  Future<void> setWakeSensitivity(double value) async {
    await updateSettings(
      (s) => s.copyWith(wakeSensitivity: value.clamp(0.2, 1.0)),
    );
  }

  Future<void> setTtsSpeechRate(double value) async {
    await updateSettings(
      (s) => s.copyWith(ttsSpeechRate: value.clamp(0.25, 0.9)),
    );
  }

  Future<void> setGemmaModelPath(String? path) async {
    await updateSettings(
      (s) => path == null
          ? s.copyWith(clearGemmaModelPath: true)
          : s.copyWith(gemmaModelPath: path),
    );
  }

  Future<void> setLiteRtBackend(LiteRtBackend backend) async {
    await updateSettings((s) => s.copyWith(liteRtBackend: backend));
  }

  Future<void> completeAiSetup() async {
    await updateSettings((s) => s.copyWith(aiSetupCompleted: true));
  }

  Future<String?> readGeminiApiKey() => _repository.getGeminiApiKey();
}

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AsyncValue<AppSettings>>(
  (ref) => SettingsNotifier(ref.watch(settingsRepositoryProvider)),
);
