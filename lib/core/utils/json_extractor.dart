import 'dart:convert';

/// Helper to safely extract a JSON object from LLM outputs that may include
/// markdown code fences, `<thought>` blocks, or conversational preamble.
class JsonExtractor {
  JsonExtractor._();

  static Map<String, dynamic> extractJsonObject(String rawText) {
    final cleaned = _stripThinkingAndFences(rawText).trim();

    // Direct parse attempt
    try {
      final decoded = jsonDecode(cleaned);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      // Fall through to balanced-brace extraction
    }

    // Locate first balanced {...} block
    final start = cleaned.indexOf('{');
    if (start == -1) {
      throw FormatException(
        'No JSON object found in model output: ${_preview(cleaned)}',
      );
    }

    var depth = 0;
    var inString = false;
    var escaped = false;

    for (var i = start; i < cleaned.length; i++) {
      final ch = cleaned[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == r'\' && inString) {
        escaped = true;
        continue;
      }
      if (ch == '"') {
        inString = !inString;
        continue;
      }
      if (inString) continue;

      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          final slice = cleaned.substring(start, i + 1);
          final decoded = jsonDecode(slice);
          if (decoded is Map<String, dynamic>) {
            return decoded;
          }
          throw const FormatException('Extracted JSON is not an object.');
        }
      }
    }

    throw FormatException(
      'Unterminated JSON object in model output: ${_preview(cleaned)}',
    );
  }

  static String _stripThinkingAndFences(String text) {
    var result = text;
    // Remove Gemma/reasoning <thought>...</thought> or <|thought|> blocks if any
    result = result.replaceAll(
      RegExp(r'<thought>[\s\S]*?</thought>', caseSensitive: false),
      '',
    );
    // Remove markdown json fences
    result = result.replaceAll(
      RegExp(r'```(?:json)?\s*', caseSensitive: false),
      '',
    );
    result = result.replaceAll('```', '');
    return result;
  }

  static String _preview(String text) {
    if (text.length <= 160) return text;
    return '${text.substring(0, 160)}...';
  }
}
