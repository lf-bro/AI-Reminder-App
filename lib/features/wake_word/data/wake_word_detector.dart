class WakeWordMatch {
  const WakeWordMatch({
    required this.matched,
    required this.matchedPhrase,
    required this.trailingCommand,
  });

  final bool matched;
  final String matchedPhrase;

  /// Any words spoken immediately after the wake phrase in the same utterance.
  final String trailingCommand;
}

/// Lightweight, unit-testable wake-phrase detector with phonetic fuzzy
/// tolerances tuned for on-device speech-to-text partials.
class WakeWordDetector {
  WakeWordDetector._();

  static const Map<String, List<String>> _phoneticAliases = {
    'hey nova': [
      'hey nova',
      'hey noah',
      'hey nora',
      'hey over',
      'a nova',
      'ok nova',
      'hi nova',
    ],
    'hey reminder': [
      'hey reminder',
      'hey reminders',
      'a reminder',
      'ok reminder',
      'hi reminder',
    ],
  };

  static WakeWordMatch match({
    required String transcript,
    required String wakePhrase,
    required double sensitivity,
  }) {
    final normalizedInput = _normalize(transcript);
    final normalizedTarget = _normalize(wakePhrase);
    if (normalizedInput.isEmpty || normalizedTarget.isEmpty) {
      return const WakeWordMatch(
        matched: false,
        matchedPhrase: '',
        trailingCommand: '',
      );
    }

    final candidates = <String>[normalizedTarget];
    if (sensitivity >= 0.6) {
      final aliases = _phoneticAliases[normalizedTarget];
      if (aliases != null) {
        for (final alias in aliases) {
          if (!candidates.contains(alias)) {
            candidates.add(alias);
          }
        }
      }
    }

    for (final candidate in candidates) {
      final idx = normalizedInput.indexOf(candidate);
      if (idx != -1) {
        final trailing = normalizedInput
            .substring(idx + candidate.length)
            .trim();
        return WakeWordMatch(
          matched: true,
          matchedPhrase: candidate,
          trailingCommand: trailing,
        );
      }
    }

    // Token-level similarity fallback when sensitivity is high (>= 0.8)
    if (sensitivity >= 0.8) {
      final targetTokens = normalizedTarget.split(' ');
      final inputTokens = normalizedInput.split(' ');
      if (targetTokens.length == 2 && inputTokens.length >= 2) {
        for (var i = 0; i <= inputTokens.length - 2; i++) {
          final firstMatch =
              _levenshtein(inputTokens[i], targetTokens[0]) <= 1;
          final secondMatch =
              _levenshtein(inputTokens[i + 1], targetTokens[1]) <= 1;
          if (firstMatch && secondMatch) {
            final trailing = inputTokens.sublist(i + 2).join(' ').trim();
            return WakeWordMatch(
              matched: true,
              matchedPhrase: '${inputTokens[i]} ${inputTokens[i + 1]}',
              trailingCommand: trailing,
            );
          }
        }
      }
    }

    return const WakeWordMatch(
      matched: false,
      matchedPhrase: '',
      trailingCommand: '',
    );
  }

  static String _normalize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);

    for (var i = 0; i < a.length; i++) {
      curr[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        curr[j + 1] = [
          curr[j] + 1,
          prev[j + 1] + 1,
          prev[j] + cost,
        ].reduce((v, e) => v < e ? v : e);
      }
      for (var j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }
}
