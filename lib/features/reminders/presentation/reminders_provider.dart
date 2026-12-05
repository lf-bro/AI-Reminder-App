import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/reminder_repository.dart';
import '../domain/ai_intent_result.dart';
import '../domain/reminder_item.dart';

final reminderRepositoryProvider = Provider<ReminderRepository>(
  (ref) => ReminderRepository(),
);

class RemindersNotifier extends StateNotifier<AsyncValue<List<ReminderItem>>> {
  RemindersNotifier(this._repository) : super(const AsyncValue.loading()) {
    refresh();
  }

  final ReminderRepository _repository;

  Future<void> refresh() async {
    try {
      final items = await _repository.fetchAll();
      state = AsyncValue.data(items);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<ReminderItem> createFromIntent({
    required AIIntentResult result,
    required String rawTranscript,
  }) async {
    final created = await _repository.createFromIntent(
      intentResult: result,
      rawTranscript: rawTranscript,
    );
    await refresh();
    return created;
  }

  Future<void> toggleCompleted(ReminderItem item) async {
    await _repository.toggleCompleted(item);
    await refresh();
  }

  Future<void> deleteItem(ReminderItem item) async {
    await _repository.delete(item);
    await refresh();
  }

  Future<void> restoreItem(ReminderItem item) async {
    await _repository.upsert(item);
    await refresh();
  }
}

final remindersProvider =
    StateNotifierProvider<RemindersNotifier, AsyncValue<List<ReminderItem>>>(
  (ref) => RemindersNotifier(ref.watch(reminderRepositoryProvider)),
);
