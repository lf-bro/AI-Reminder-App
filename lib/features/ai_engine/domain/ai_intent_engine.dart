import '../../reminders/domain/ai_intent_result.dart';
import '../../reminders/domain/reminder_item.dart';

/// Typed exception thrown by Cloud or On-Device [AIIntentEngine] implementations.
class AIEngineException implements Exception {
  const AIEngineException(this.message, {this.isRecoverable = true, this.cause});

  final String message;
  final bool isRecoverable;
  final Object? cause;

  @override
  String toString() => 'AIEngineException: $message';
}

/// Abstract contract for hybrid intent parsing (Cloud Gemini vs On-Device Gemma 4 E2B).
abstract class AIIntentEngine {
  String get engineId;
  String get displayName;

  Future<bool> isReady();

  Future<AIIntentResult> parseIntent({
    required String transcript,
    required DateTime now,
    required String timeZoneName,
    List<ReminderItem> activeReminders = const [],
  });
}

/// Shared prompt construction for both structured Cloud Gemini and
/// template-constrained On-Device Gemma 4 E2B.
class AIIntentPromptBuilder {
  AIIntentPromptBuilder._();

  static const String systemInstructions = '''
You are Nova, a concise, accurate voice-to-action assistant inside an AI Reminder & Notes app.
Your job is to convert raw speech-to-text transcripts into ONE strict JSON object matching this exact schema:
{
  "intent": "CREATE_NOTE_WITH_REMINDER | CREATE_NOTE_ONLY | QUERY_REMINDERS | UNKNOWN",
  "title": "Concise actionable title (max 6 words)",
  "note_body": "Full cleaned-up note content",
  "reminder_datetime_iso": "YYYY-MM-DDTHH:mm:ssZ or null if no time specified",
  "recurrence": "NONE | DAILY | WEEKLY | MONTHLY",
  "priority": "LOW | MEDIUM | HIGH",
  "spoken_confirmation": "Natural, friendly 1-sentence TTS response confirming the action"
}

Rules:
1. Resolve relative dates/times ("tomorrow at 10:30 AM", "in 20 minutes", "next Monday", "tonight") using the provided Current Local Time, Local UTC Offset, and IANA Timezone, then convert the target timestamp to UTC ISO-8601 ending in Z.
2. If no specific reminder date/time is mentioned, set "reminder_datetime_iso" to null and "intent" to "CREATE_NOTE_ONLY" (unless the user is asking about existing reminders, in which case use "QUERY_REMINDERS").
3. If the user asks about their schedule or reminders, set "intent" to "QUERY_REMINDERS" and summarize matching active reminders in "spoken_confirmation".
4. Keep "title" <= 6 words and actionable. Clean up filler words in "note_body".
5. Set "priority" to "HIGH" for urgent/critical/deadline tasks, "LOW" for casual/someday items, otherwise "MEDIUM".
6. Return ONLY valid JSON with no markdown, no code fences, and no extra commentary.
''';

  static String buildUserPayload({
    required String transcript,
    required DateTime now,
    required String timeZoneName,
    List<ReminderItem> activeReminders = const [],
  }) {
    final offset = now.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final absHours = offset.inHours.abs().toString().padLeft(2, '0');
    final absMins = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    final localIsoWithOffset =
        '${now.toIso8601String().split('.').first}$sign$absHours:$absMins';

    final buffer = StringBuffer()
      ..writeln('Current Local Time: $localIsoWithOffset')
      ..writeln('Current UTC Time: ${now.toUtc().toIso8601String()}')
      ..writeln('User Timezone: $timeZoneName')
      ..writeln('User Speech Transcript: "$transcript"');

    if (activeReminders.isNotEmpty) {
      buffer.writeln('Active Saved Reminders/Notes (for QUERY_REMINDERS):');
      for (final item in activeReminders.take(12)) {
        final dueStr = item.reminderAt?.toIso8601String() ?? 'No due time';
        buffer.writeln(
          '- [${item.priority.wireValue}] ${item.title} ($dueStr): ${item.noteBody}',
        );
      }
    }

    return buffer.toString().trim();
  }

  /// Strict Gemma 4 E2B conversation turn template with JSON priming.
  static String buildGemmaTurnPrompt({
    required String transcript,
    required DateTime now,
    required String timeZoneName,
    List<ReminderItem> activeReminders = const [],
  }) {
    final payload = buildUserPayload(
      transcript: transcript,
      now: now,
      timeZoneName: timeZoneName,
      activeReminders: activeReminders,
    );

    return '''
<start_of_turn>user
$systemInstructions

Example:
User Speech Transcript: "Remind me to buy milk tomorrow at 9 AM"
Output:
{"intent":"CREATE_NOTE_WITH_REMINDER","title":"Buy milk","note_body":"Buy milk from the store.","reminder_datetime_iso":"2026-12-06T03:15:00Z","recurrence":"NONE","priority":"MEDIUM","spoken_confirmation":"Got it. Reminding you to buy milk tomorrow at 9 AM."}

Now parse this request and output ONLY valid JSON:
$payload<end_of_turn>
<start_of_turn>model
''';
  }
}
