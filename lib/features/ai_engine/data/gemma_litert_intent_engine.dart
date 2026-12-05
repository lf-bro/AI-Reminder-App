import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/json_extractor.dart';
import '../../reminders/domain/ai_intent_result.dart';
import '../../reminders/domain/reminder_item.dart';
import '../../settings/domain/app_settings.dart';
import '../domain/ai_intent_engine.dart';
import 'gemma_model_manager.dart';
import 'litert_lm_channel.dart';

/// On-Device AI Intent Engine powered by quantized Gemma 4 E2B via Google LiteRT-LM.
class GemmaLiteRtIntentEngine implements AIIntentEngine {
  GemmaLiteRtIntentEngine({
    required LiteRtLmChannel channel,
    required GemmaModelManager modelManager,
    required String? modelPath,
    required LiteRtBackend backend,
  })  : _channel = channel,
        _modelManager = modelManager,
        _modelPath = modelPath,
        _backend = backend;

  final LiteRtLmChannel _channel;
  final GemmaModelManager _modelManager;
  final String? _modelPath;
  final LiteRtBackend _backend;
  final Uuid _uuid = const Uuid();

  @override
  String get engineId => 'gemma_4_e2b_litert_lm';

  @override
  String get displayName => 'Gemma 4 E2B (On-Device)';

  @override
  Future<bool> isReady() async {
    if (kIsWeb) return false;
    final stored = await _modelManager.inspectModel(_modelPath);
    if (!stored.exists) return false;
    final status = await _channel.getRuntimeStatus();
    return status.nativeLibraryLinked;
  }

  @override
  Future<AIIntentResult> parseIntent({
    required String transcript,
    required DateTime now,
    required String timeZoneName,
    List<ReminderItem> activeReminders = const [],
  }) async {
    if (kIsWeb) {
      throw const AIEngineException(
        'On-Device Gemma 4 E2B is only supported on Android & iOS. Open Settings and switch to Cloud · Gemini API for Web.',
      );
    }

    final stored = await _modelManager.inspectModel(_modelPath);
    if (!stored.exists || stored.path == null) {
      throw const AIEngineException(
        'Gemma 4 E2B model file (.litertlm) is not installed. Import or download it in Settings → On-Device Model Manager.',
      );
    }

    final file = File(stored.path!);
    if (!await file.exists()) {
      throw const AIEngineException(
        'Configured Gemma 4 E2B model file could not be found on disk.',
      );
    }

    try {
      final status = await _channel.getRuntimeStatus();
      if (!status.nativeLibraryLinked) {
        throw AIEngineException(
          status.detail ??
              'LiteRT-LM native dependency is not linked in this build. Enable litertlm-android in build.gradle.kts or add LiteRTLM SPM package on iOS.',
        );
      }

      final needsInit = !status.isModelLoaded ||
          status.loadedModelPath != stored.path ||
          status.activeBackend != _backend.wireValue;

      if (needsInit) {
        await _channel.initializeModel(
          modelPath: stored.path!,
          backend: _backend,
          maxTokens: 512,
          temperature: 0.1,
          topK: 20,
        );
      }

      final prompt = AIIntentPromptBuilder.buildGemmaTurnPrompt(
        transcript: transcript,
        now: now,
        timeZoneName: timeZoneName,
        activeReminders: activeReminders,
      );

      final rawOutput = await _channel.generate(
        prompt: prompt,
        requestId: _uuid.v4(),
      );

      if (rawOutput.trim().isEmpty) {
        throw const AIEngineException(
          'Gemma 4 E2B returned an empty completion.',
        );
      }

      final jsonMap = JsonExtractor.extractJsonObject(rawOutput);
      return AIIntentResult.fromJson(
        jsonMap,
        engineUsed: displayName,
        referenceNow: now,
      );
    } on PlatformException catch (e) {
      throw AIEngineException(
        e.message ?? 'LiteRT-LM native inference failed (${e.code}).',
        cause: e,
      );
    } on FormatException catch (e) {
      throw AIEngineException(
        'Gemma 4 E2B produced invalid JSON: ${e.message}',
        cause: e,
      );
    }
  }
}
