import 'package:ai_reminder_app/core/theme/app_theme.dart';
import 'package:ai_reminder_app/core/utils/json_extractor.dart';
import 'package:ai_reminder_app/features/reminders/domain/ai_intent_result.dart';
import 'package:ai_reminder_app/features/reminders/domain/reminder_item.dart';
import 'package:ai_reminder_app/features/reminders/presentation/widgets/live_transcript_pill.dart';
import 'package:ai_reminder_app/features/reminders/presentation/widgets/reminder_card.dart';
import 'package:ai_reminder_app/features/reminders/presentation/widgets/voice_orb.dart';
import 'package:ai_reminder_app/features/wake_word/data/wake_word_detector.dart';
import 'package:ai_reminder_app/features/wake_word/presentation/voice_pipeline_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JsonExtractor', () {
    test('extracts JSON wrapped in markdown fences and thought tags', () {
      const raw = '''
<thought>User wants a reminder tomorrow at 10:30 AM.</thought>
```json
{
  "intent": "CREATE_NOTE_WITH_REMINDER",
  "title": "Send updated logo mockup",
  "note_body": "Client wants the logo in navy blue. Send updated mockup.",
  "reminder_datetime_iso": "2026-12-06T04:45:00Z",
  "recurrence": "NONE",
  "priority": "HIGH",
  "spoken_confirmation": "Got it. I will remind you to send the updated mockup tomorrow at 10:30 AM."
}
```
''';
      final parsed = JsonExtractor.extractJsonObject(raw);
      expect(parsed['intent'], 'CREATE_NOTE_WITH_REMINDER');
      expect(parsed['priority'], 'HIGH');
    });

    test('throws FormatException when no JSON object exists', () {
      expect(
        () => JsonExtractor.extractJsonObject('Sorry, I did not catch that.'),
        throwsFormatException,
      );
    });
  });

  group('AIIntentResult', () {
    test('parses valid structured output with reminder timestamp', () {
      final result = AIIntentResult.fromJson(
        {
          'intent': 'CREATE_NOTE_WITH_REMINDER',
          'title': 'Buy milk',
          'note_body': 'Buy milk from the store',
          'reminder_datetime_iso': '2030-01-15T09:00:00Z',
          'recurrence': 'DAILY',
          'priority': 'MEDIUM',
          'spoken_confirmation': 'Got it. Reminding you daily at 9 AM.',
        },
        engineUsed: 'Gemini (gemini-2.5-flash)',
        referenceNow: DateTime(2030, 1, 14, 12, 0),
      );

      expect(result.intent, AIIntentType.createNoteWithReminder);
      expect(result.recurrence, RecurrenceRule.daily);
      expect(result.priority, ReminderPriority.medium);
      expect(result.parsedLocalDateTime, isNotNull);
    });

    test(
      'normalizes CREATE_NOTE_WITH_REMINDER without time to CREATE_NOTE_ONLY',
      () {
        final result = AIIntentResult.fromJson({
          'intent': 'CREATE_NOTE_WITH_REMINDER',
          'title': 'Navy blue logo',
          'note_body': 'Client wants the logo in navy blue.',
          'reminder_datetime_iso': null,
          'recurrence': 'NONE',
          'priority': 'LOW',
          'spoken_confirmation': 'Saved your note about the navy blue logo.',
        }, engineUsed: 'Gemma 4 E2B (On-Device)');

        expect(result.intent, AIIntentType.createNoteOnly);
        expect(result.parsedLocalDateTime, isNull);
      },
    );
  });

  group('WakeWordDetector', () {
    test('matches exact wake phrase and preserves trailing command', () {
      final match = WakeWordDetector.match(
        transcript: 'Hey Nova, remind me to call Alex at 5 PM',
        wakePhrase: 'hey nova',
        sensitivity: 0.75,
      );

      expect(match.matched, isTrue);
      expect(match.trailingCommand, 'remind me to call alex at 5 pm');
    });

    test('matches phonetic alias when sensitivity >= 0.6', () {
      final match = WakeWordDetector.match(
        transcript: 'Hey Noah take a note',
        wakePhrase: 'hey nova',
        sensitivity: 0.75,
      );

      expect(match.matched, isTrue);
      expect(match.trailingCommand, 'take a note');
    });

    test('does not match unrelated speech', () {
      final match = WakeWordDetector.match(
        transcript: 'The weather looks sunny today',
        wakePhrase: 'hey nova',
        sensitivity: 0.75,
      );

      expect(match.matched, isFalse);
    });
  });

  group('Core UI Widgets', () {
    testWidgets(
      'VoiceOrb, LiveTranscriptPill, and ReminderCard render cleanly',
      (tester) async {
        final now = DateTime.now();
        final item = ReminderItem(
          id: 'rem-1',
          notificationId: 101,
          intent: AIIntentType.createNoteWithReminder,
          title: 'Send updated mockup',
          noteBody: 'Client wants the logo in navy blue.',
          rawTranscript: 'Send updated mockup tomorrow at 10:30 AM',
          reminderAt: now.add(const Duration(hours: 3)),
          recurrence: RecurrenceRule.none,
          priority: ReminderPriority.high,
          tags: const ['Reminder', 'Design'],
          isCompleted: false,
          createdAt: now,
          updatedAt: now,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    VoiceOrb(
                      phase: VoiceAssistantPhase.passiveListening,
                      soundLevel: 0.35,
                      onTap: () {},
                    ),
                    LiveTranscriptPill(
                      pipelineState: VoicePipelineState.initial().copyWith(
                        phase: VoiceAssistantPhase.activeListening,
                        liveTranscript: 'Remind me to send the mockup',
                      ),
                      wakePhrase: 'Hey Nova',
                    ),
                    ReminderCard(
                      item: item,
                      onToggleComplete: () {},
                      onDelete: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.text('"Remind me to send the mockup"'), findsOneWidget);
        expect(find.text('Send updated mockup'), findsOneWidget);
        expect(find.text('HIGH'), findsOneWidget);
        expect(find.text('#Design'), findsOneWidget);
      },
    );
  });
}
