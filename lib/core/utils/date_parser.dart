/// Utilities for safely parsing AI-returned ISO-8601 timestamps and
/// resolving edge cases (past times, missing Z offset, etc.).
class DateParser {
  DateParser._();

  /// Parses an ISO-8601 string into a local [DateTime].
  /// Returns null if [isoString] is null, empty, or `"null"`.
  static DateTime? parseIsoToLocal(String? isoString, {DateTime? reference}) {
    if (isoString == null) return null;
    final trimmed = isoString.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') return null;

    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;

    final local = parsed.isUtc ? parsed.toLocal() : parsed;

    // If the model emitted a past date within the last 12 hours when the user
    // likely meant the upcoming occurrence (e.g., "at 9 AM" when it's 10 AM),
    // keep the parsed time if it's more than 12h old, or bump by 1 day if just
    // slightly in the past on the same day.
    final now = reference ?? DateTime.now();
    if (local.isBefore(now) &&
        now.difference(local) < const Duration(hours: 12) &&
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return local.add(const Duration(days: 1));
    }
    return local;
  }
}
