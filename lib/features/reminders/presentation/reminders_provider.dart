import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/reminder_repository.dart';
import '../domain/ai_intent_result.dart';
import '../domain/reminder_item.dart';

final reminderRepositoryProvider = Provider<ReminderRepository>(
  (ref) => ReminderRepository(),
);

class RemindersNotifier extends AsyncNotifier<List<ReminderItem>> {
  ReminderRepository get _repository => ref.read(reminderRepositoryProvider);

  @override
  Future<List<ReminderItem>> build() {
    // Initial load. The state is AsyncLoading until this completes.
    return ref.watch(reminderRepositoryProvider).fetchAll();
  }

  Future<void> refresh() async {
    // Keeps the old data visible while reloading and catches errors for you.
    state = await AsyncValue.guard(_repository.fetchAll);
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
    AsyncNotifierProvider<RemindersNotifier, List<ReminderItem>>(
      RemindersNotifier.new,
    );
