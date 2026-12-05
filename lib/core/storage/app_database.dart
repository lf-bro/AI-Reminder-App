import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Singleton SQLite database helper for persisting notes and scheduled reminders.
class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  static const String _dbName = 'nova_ai_reminders.db';
  static const int _dbVersion = 1;
  static const String tableReminders = 'reminders';

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _openDatabase();
    return _db!;
  }

  Future<Database> _openDatabase() async {
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, _dbName);
    return openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $tableReminders (
            id TEXT PRIMARY KEY,
            notification_id INTEGER NOT NULL,
            intent TEXT NOT NULL,
            title TEXT NOT NULL,
            note_body TEXT NOT NULL,
            raw_transcript TEXT NOT NULL,
            reminder_at_ms INTEGER,
            recurrence TEXT NOT NULL,
            priority TEXT NOT NULL,
            tags TEXT NOT NULL,
            is_completed INTEGER NOT NULL DEFAULT 0,
            created_at_ms INTEGER NOT NULL,
            updated_at_ms INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE INDEX idx_reminders_due
          ON $tableReminders (is_completed, reminder_at_ms)
        ''');
      },
    );
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
    }
  }
}
