import '../../../core/utils/date_parser.dart';

/// Strict intent types returned by both Gemini Cloud and Gemma 4 E2B On-Device engines.
enum AIIntentType {
  createNoteWithReminder('CREATE_NOTE_WITH_REMINDER'),
  createNoteOnly('CREATE_NOTE_ONLY'),
  queryReminders('QUERY_REMINDERS'),
  unknown('UNKNOWN');

  const AIIntentType(this.wireValue);
  final String wireValue;

  static AIIntentType fromWire(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    return AIIntentType.values.firstWhere(
      (e) => e.wireValue == normalized,
      orElse: () => AIIntentType.unknown,
    );
  }
}

enum RecurrenceRule {
  none('NONE'),
  daily('DAILY'),
  weekly('WEEKLY'),
  monthly('MONTHLY');

  const RecurrenceRule(this.wireValue);
  final String wireValue;

  String get displayLabel => switch (this) {
        RecurrenceRule.none => 'Once',
        RecurrenceRule.daily => 'Daily',
        RecurrenceRule.weekly => 'Weekly',
        RecurrenceRule.monthly => 'Monthly',
      };

  static RecurrenceRule fromWire(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    return RecurrenceRule.values.firstWhere(
      (e) => e.wireValue == normalized,
      orElse: () => RecurrenceRule.none,
    );
  }
}

enum ReminderPriority {
  low('LOW'),
  medium('MEDIUM'),
  high('HIGH');

  const ReminderPriority(this.wireValue);
  final String wireValue;

  String get displayLabel => switch (this) {
        ReminderPriority.low => 'Low',
        ReminderPriority.medium => 'Medium',
        ReminderPriority.high => 'High',
      };

  static ReminderPriority fromWire(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    return ReminderPriority.values.firstWhere(
      (e) => e.wireValue == normalized,
      orElse: () => ReminderPriority.medium,
    );
  }
}

/// Structured output parsed from the active [AIIntentEngine].
class AIIntentResult {
  const AIIntentResult({
    required this.intent,
    required this.title,
    required this.noteBody,
    required this.reminderDatetimeIso,
    required this.recurrence,
    required this.priority,
    required this.spokenConfirmation,
    required this.engineUsed,
    this.parsedLocalDateTime,
  });

  final AIIntentType intent;
  final String title;
  final String noteBody;
  final String? reminderDatetimeIso;
  final RecurrenceRule recurrence;
  final ReminderPriority priority;
  final String spokenConfirmation;
  final String engineUsed;
  final DateTime? parsedLocalDateTime;

  factory AIIntentResult.fromJson(
    Map<String, dynamic> json, {
    required String engineUsed,
    DateTime? referenceNow,
  }) {
    final isoRaw = json['reminder_datetime_iso']?.toString();
    final parsedDate = DateParser.parseIsoToLocal(
      isoRaw,
      reference: referenceNow,
    );
    var intent = AIIntentType.fromWire(json['intent']?.toString());

    // Normalize intent if model marked CREATE_NOTE_WITH_REMINDER without a valid timestamp
    if (intent == AIIntentType.createNoteWithReminder && parsedDate == null) {
      intent = AIIntentType.createNoteOnly;
    } else if (intent == AIIntentType.createNoteOnly && parsedDate != null) {
      intent = AIIntentType.createNoteWithReminder;
    }

    final rawTitle = (json['title']?.toString() ?? '').trim();
    final rawBody = (json['note_body']?.toString() ?? '').trim();
    final rawSpeech = (json['spoken_confirmation']?.toString() ?? '').trim();

    return AIIntentResult(
      intent: intent,
      title: rawTitle.isNotEmpty ? rawTitle : 'Voice Note',
      noteBody: rawBody.isNotEmpty ? rawBody : rawTitle,
      reminderDatetimeIso: parsedDate?.toUtc().toIso8601String(),
      parsedLocalDateTime: parsedDate,
      recurrence: RecurrenceRule.fromWire(json['recurrence']?.toString()),
      priority: ReminderPriority.fromWire(json['priority']?.toString()),
      spokenConfirmation: rawSpeech.isNotEmpty
          ? rawSpeech
          : 'Got it. I saved that for you.',
      engineUsed: engineUsed,
    );
  }

  Map<String, dynamic> toJson() => {
        'intent': intent.wireValue,
        'title': title,
        'note_body': noteBody,
        'reminder_datetime_iso': reminderDatetimeIso,
        'recurrence': recurrence.wireValue,
        'priority': priority.wireValue,
        'spoken_confirmation': spokenConfirmation,
      };
}
