import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_provider.dart';
import '../data/gemini_intent_engine.dart';
import '../data/gemma_litert_intent_engine.dart';
import '../data/gemma_model_manager.dart';
import '../data/litert_lm_channel.dart';
import '../domain/ai_intent_engine.dart';

final liteRtLmChannelProvider = Provider<LiteRtLmChannel>(
  (ref) => LiteRtLmChannel(),
);

final gemmaModelManagerProvider = Provider<GemmaModelManager>(
  (ref) => GemmaModelManager(),
);

/// Provides the currently selected [AIIntentEngine] (Cloud Gemini vs On-Device Gemma 4 E2B).
final activeAIEngineProvider = Provider<AIIntentEngine>((ref) {
  final AppSettings settings =
      ref.watch(settingsProvider).value ?? AppSettings.defaults();
  final secureStorage = ref.watch(secureStorageServiceProvider);
  final channel = ref.watch(liteRtLmChannelProvider);
  final modelManager = ref.watch(gemmaModelManagerProvider);

  return switch (settings.engineMode) {
    AIEngineMode.cloudGemini => GeminiIntentEngine(
      secureStorage: secureStorage,
      modelName: settings.geminiModel,
    ),
    AIEngineMode.onDeviceGemma => GemmaLiteRtIntentEngine(
      channel: channel,
      modelManager: modelManager,
      modelPath: settings.gemmaModelPath,
      backend: settings.liteRtBackend,
    ),
  };
});

final liteRtRuntimeStatusProvider =
    FutureProvider.autoDispose<LiteRtRuntimeStatus>((ref) {
      return ref.watch(liteRtLmChannelProvider).getRuntimeStatus();
    });

final deviceMemoryInfoProvider = FutureProvider.autoDispose<DeviceMemoryInfo>((
  ref,
) {
  return ref.watch(liteRtLmChannelProvider).getDeviceMemoryInfo();
});

final storedGemmaModelProvider =
    FutureProvider.autoDispose<StoredGemmaModelInfo>((ref) {
      final path = ref.watch(settingsProvider).value?.gemmaModelPath;
      return ref.watch(gemmaModelManagerProvider).inspectModel(path);
    });
