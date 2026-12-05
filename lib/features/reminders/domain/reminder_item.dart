import 'ai_intent_result.dart';

/// Persisted note or scheduled reminder item stored in SQLite.
class ReminderItem {
  const ReminderItem({
    required this.id,
    required this.notificationId,
    required this.intent,
    required this.title,
    required this.noteBody,
    required this.rawTranscript,
    required this.reminderAt,
    required this.recurrence,
    required this.priority,
    required this.tags,
    required this.isCompleted,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final int notificationId;
  final AIIntentType intent;
  final String title;
  final String noteBody;
  final String rawTranscript;
  final DateTime? reminderAt;
  final RecurrenceRule recurrence;
  final ReminderPriority priority;
  final List<String> tags;
  final bool isCompleted;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isNoteOnly => reminderAt == null;

  bool get isOverdue {
    final due = reminderAt;
    if (due == null || isCompleted) return false;
    return due.isBefore(DateTime.now());
  }

  bool isDueToday(DateTime now) {
    final due = reminderAt;
    if (due == null) return false;
    return due.year == now.year &&
        due.month == now.month &&
        due.day == now.day;
  }

  bool isUpcomingAfterToday(DateTime now) {
    final due = reminderAt;
    if (due == null) return false;
    final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    return due.isAfter(endOfToday);
  }

  ReminderItem copyWith({
    String? id,
    int? notificationId,
    AIIntentType? intent,
    String? title,
    String? noteBody,
    String? rawTranscript,
    DateTime? reminderAt,
    bool clearReminderAt = false,
    RecurrenceRule? recurrence,
    ReminderPriority? priority,
    List<String>? tags,
    bool? isCompleted,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ReminderItem(
      id: id ?? this.id,
      notificationId: notificationId ?? this.notificationId,
      intent: intent ?? this.intent,
      title: title ?? this.title,
      noteBody: noteBody ?? this.noteBody,
      rawTranscript: rawTranscript ?? this.rawTranscript,
      reminderAt: clearReminderAt ? null : (reminderAt ?? this.reminderAt),
      recurrence: recurrence ?? this.recurrence,
      priority: priority ?? this.priority,
      tags: tags ?? this.tags,
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'notification_id': notificationId,
      'intent': intent.wireValue,
      'title': title,
      'note_body': noteBody,
      'raw_transcript': rawTranscript,
      'reminder_at_ms': reminderAt?.millisecondsSinceEpoch,
      'recurrence': recurrence.wireValue,
      'priority': priority.wireValue,
      'tags': tags.join('|'),
      'is_completed': isCompleted ? 1 : 0,
      'created_at_ms': createdAt.millisecondsSinceEpoch,
      'updated_at_ms': updatedAt.millisecondsSinceEpoch,
    };
  }

  factory ReminderItem.fromMap(Map<String, Object?> map) {
    final reminderMs = map['reminder_at_ms'] as int?;
    final rawTags = (map['tags'] as String? ?? '').trim();
    return ReminderItem(
      id: map['id'] as String,
      notificationId: map['notification_id'] as int,
      intent: AIIntentType.fromWire(map['intent'] as String?),
      title: map['title'] as String,
      noteBody: map['note_body'] as String,
      rawTranscript: map['raw_transcript'] as String,
      reminderAt: reminderMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(reminderMs),
      recurrence: RecurrenceRule.fromWire(map['recurrence'] as String?),
      priority: ReminderPriority.fromWire(map['priority'] as String?),
      tags: rawTags.isEmpty
          ? const []
          : rawTags.split('|').where((t) => t.isNotEmpty).toList(),
      isCompleted: (map['is_completed'] as int? ?? 0) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        map['created_at_ms'] as int,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        map['updated_at_ms'] as int,
      ),
    );
  }
}
