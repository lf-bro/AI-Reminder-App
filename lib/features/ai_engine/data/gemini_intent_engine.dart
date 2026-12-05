import 'package:google_generative_ai/google_generative_ai.dart';

import '../../../core/storage/secure_storage_service.dart';
import '../../../core/utils/json_extractor.dart';
import '../../reminders/domain/ai_intent_result.dart';
import '../../reminders/domain/reminder_item.dart';
import '../domain/ai_intent_engine.dart';

/// Cloud AI Intent Engine powered by Google Gemini API with enforced
/// Structured Outputs (`responseMimeType: application/json` + `Schema`).
class GeminiIntentEngine implements AIIntentEngine {
  GeminiIntentEngine({
    required SecureStorageService secureStorage,
    required String modelName,
  })  : _secureStorage = secureStorage,
        _modelName = modelName;

  final SecureStorageService _secureStorage;
  final String _modelName;

  @override
  String get engineId => 'gemini:$_modelName';

  @override
  String get displayName => 'Gemini ($_modelName)';

  static final Schema _intentSchema = Schema.object(
    description: 'Structured voice command intent for AI Reminder App.',
    properties: {
      'intent': Schema.enumString(
        enumValues: AIIntentType.values.map((e) => e.wireValue).toList(),
        description: 'Classified intent of the spoken request.',
      ),
      'title': Schema.string(
        description: 'Concise actionable title (maximum 6 words).',
      ),
      'note_body': Schema.string(
        description: 'Full cleaned-up note or reminder content.',
      ),
      'reminder_datetime_iso': Schema.string(
        description:
            'Target UTC ISO-8601 timestamp YYYY-MM-DDTHH:mm:ssZ, or null if no time is specified.',
        nullable: true,
      ),
      'recurrence': Schema.enumString(
        enumValues: RecurrenceRule.values.map((e) => e.wireValue).toList(),
        description: 'Recurrence cadence.',
      ),
      'priority': Schema.enumString(
        enumValues: ReminderPriority.values.map((e) => e.wireValue).toList(),
        description: 'Urgency level.',
      ),
      'spoken_confirmation': Schema.string(
        description:
            'Natural, friendly 1-sentence TTS response confirming the action.',
      ),
    },
    requiredProperties: const [
      'intent',
      'title',
      'note_body',
      'reminder_datetime_iso',
      'recurrence',
      'priority',
      'spoken_confirmation',
    ],
  );

  @override
  Future<bool> isReady() async {
    final key = await _secureStorage.getGeminiApiKey();
    return key != null && key.isNotEmpty;
  }

  @override
  Future<AIIntentResult> parseIntent({
    required String transcript,
    required DateTime now,
    required String timeZoneName,
    List<ReminderItem> activeReminders = const [],
  }) async {
    final apiKey = await _secureStorage.getGeminiApiKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw const AIEngineException(
        'Gemini API key is missing. Open Settings to enter your API key or switch to On-Device Gemma 4 E2B.',
      );
    }

    final model = GenerativeModel(
      model: _modelName,
      apiKey: apiKey,
      systemInstruction: Content.system(AIIntentPromptBuilder.systemInstructions),
      generationConfig: GenerationConfig(
        temperature: 0.1,
        maxOutputTokens: 512,
        responseMimeType: 'application/json',
        responseSchema: _intentSchema,
      ),
    );

    final userPrompt = AIIntentPromptBuilder.buildUserPayload(
      transcript: transcript,
      now: now,
      timeZoneName: timeZoneName,
      activeReminders: activeReminders,
    );

    try {
      final response = await model.generateContent([Content.text(userPrompt)]);
      final rawText = response.text;
      if (rawText == null || rawText.trim().isEmpty) {
        throw const AIEngineException(
          'Gemini returned an empty response. Please try speaking again.',
        );
      }

      final jsonMap = JsonExtractor.extractJsonObject(rawText);
      return AIIntentResult.fromJson(
        jsonMap,
        engineUsed: displayName,
        referenceNow: now,
      );
    } on GenerativeAIException catch (e) {
      throw AIEngineException(
        'Gemini API error: ${e.message}',
        cause: e,
      );
    } on FormatException catch (e) {
      throw AIEngineException(
        'Gemini returned malformed JSON: ${e.message}',
        cause: e,
      );
    } catch (e) {
      if (e is AIEngineException) rethrow;
      throw AIEngineException(
        'Unable to reach Gemini API. Check your internet connection or switch to On-Device Gemma 4 E2B.',
        cause: e,
      );
    }
  }
}
