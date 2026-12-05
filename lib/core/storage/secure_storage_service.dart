import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages sensitive credentials such as the user's Gemini API key
/// using platform-encrypted Keystore / Keychain storage (with Web fallback).
class SecureStorageService {
  SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock,
              ),
            );

  static const String _geminiApiKeyKey = 'nova_gemini_api_key';

  final FlutterSecureStorage _storage;

  Future<String?> getGeminiApiKey() async {
    try {
      final value = await _storage.read(key: _geminiApiKeyKey);
      if (value != null && value.trim().isNotEmpty) {
        return value.trim();
      }
    } catch (_) {
      if (!kIsWeb) rethrow;
    }

    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final webVal = prefs.getString(_geminiApiKeyKey);
      if (webVal != null && webVal.trim().isNotEmpty) {
        return webVal.trim();
      }
    }
    return null;
  }

  Future<void> saveGeminiApiKey(String apiKey) async {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await deleteGeminiApiKey();
      return;
    }
    try {
      await _storage.write(key: _geminiApiKeyKey, value: trimmed);
    } catch (_) {
      if (!kIsWeb) rethrow;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_geminiApiKeyKey, trimmed);
    }
  }

  Future<void> deleteGeminiApiKey() async {
    try {
      await _storage.delete(key: _geminiApiKeyKey);
    } catch (_) {
      if (!kIsWeb) rethrow;
    }
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_geminiApiKeyKey);
    }
  }
}
