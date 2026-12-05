import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/notifications/notification_service.dart';
import '../../../core/storage/app_database.dart';
import '../domain/ai_intent_result.dart';
import '../domain/reminder_item.dart';

/// Persists reminders and notes in SQLite and synchronizes scheduled
/// local notifications.
class ReminderRepository {
  ReminderRepository({
    AppDatabase? database,
    NotificationService? notificationService,
  })  : _database = database ?? AppDatabase.instance,
        _notifications = notificationService ?? NotificationService.instance;

  final AppDatabase _database;
  final NotificationService _notifications;
  final Uuid _uuid = const Uuid();

  Future<List<ReminderItem>> fetchAll() async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableReminders,
      orderBy: 'is_completed ASC, reminder_at_ms ASC, created_at_ms DESC',
    );
    return rows.map(ReminderItem.fromMap).toList();
  }

  Future<ReminderItem> createFromIntent({
    required AIIntentResult intentResult,
    required String rawTranscript,
  }) async {
    final now = DateTime.now();
    final id = _uuid.v4();
    // Deterministic positive 31-bit notification ID
    final notificationId = id.hashCode & 0x7FFFFFFF;

    final tags = _deriveSmartTags(intentResult);

    final item = ReminderItem(
      id: id,
      notificationId: notificationId,
      intent: intentResult.intent,
      title: intentResult.title,
      noteBody: intentResult.noteBody,
      rawTranscript: rawTranscript,
      reminderAt: intentResult.parsedLocalDateTime,
      recurrence: intentResult.recurrence,
      priority: intentResult.priority,
      tags: tags,
      isCompleted: false,
      createdAt: now,
      updatedAt: now,
    );

    final db = await _database.database;
    await db.insert(
      AppDatabase.tableReminders,
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    await _notifications.scheduleReminder(item);
    return item;
  }

  Future<ReminderItem> upsert(ReminderItem item) async {
    final updated = item.copyWith(updatedAt: DateTime.now());
    final db = await _database.database;
    await db.insert(
      AppDatabase.tableReminders,
      updated.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _notifications.scheduleReminder(updated);
    return updated;
  }

  Future<ReminderItem> toggleCompleted(ReminderItem item) async {
    final nextCompleted = !item.isCompleted;
    final updated = item.copyWith(
      isCompleted: nextCompleted,
      updatedAt: DateTime.now(),
    );
    final db = await _database.database;
    await db.update(
      AppDatabase.tableReminders,
      updated.toMap(),
      where: 'id = ?',
      whereArgs: [updated.id],
    );

    if (nextCompleted) {
      await _notifications.cancelReminder(updated.notificationId);
    } else {
      await _notifications.scheduleReminder(updated);
    }
    return updated;
  }

  Future<void> delete(ReminderItem item) async {
    final db = await _database.database;
    await db.delete(
      AppDatabase.tableReminders,
      where: 'id = ?',
      whereArgs: [item.id],
    );
    await _notifications.cancelReminder(item.notificationId);
  }

  Future<List<ReminderItem>> findActiveReminders({String? keyword}) async {
    final all = await fetchAll();
    final active = all.where((item) => !item.isCompleted).toList();
    if (keyword == null || keyword.trim().isEmpty) {
      return active;
    }
    final q = keyword.trim().toLowerCase();
    return active.where((item) {
      return item.title.toLowerCase().contains(q) ||
          item.noteBody.toLowerCase().contains(q) ||
          item.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();
  }

  List<String> _deriveSmartTags(AIIntentResult result) {
    final tags = <String>[];
    if (result.parsedLocalDateTime != null) {
      tags.add('Reminder');
    } else {
      tags.add('Note');
    }
    if (result.recurrence != RecurrenceRule.none) {
      tags.add(result.recurrence.displayLabel);
    }

    final text = '${result.title} ${result.noteBody}'.toLowerCase();
    const keywordMap = <String, String>{
      'client': 'Work',
      'meeting': 'Work',
      'mockup': 'Design',
      'logo': 'Design',
      'buy': 'Errands',
      'milk': 'Groceries',
      'groceries': 'Groceries',
      'doctor': 'Health',
      'medicine': 'Health',
      'gym': 'Fitness',
      'call': 'Follow-up',
      'email': 'Follow-up',
      'pay': 'Finance',
    };

    for (final entry in keywordMap.entries) {
      if (text.contains(entry.key) && !tags.contains(entry.value)) {
        tags.add(entry.value);
        if (tags.length >= 3) break;
      }
    }
    return tags;
  }
}
