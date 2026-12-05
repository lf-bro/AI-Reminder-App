import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Manages sensitive credentials such as the user's Gemini API key
/// using platform-encrypted Keystore / Keychain storage.
class SecureStorageService {
  SecureStorageService({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock,
            ),
          );

  static const String _geminiApiKeyKey = 'nova_gemini_api_key';

  final FlutterSecureStorage _storage;

  Future<String?> getGeminiApiKey() async {
    final value = await _storage.read(key: _geminiApiKeyKey);
    if (value == null || value.trim().isEmpty) return null;
    return value.trim();
  }

  Future<void> saveGeminiApiKey(String apiKey) async {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await deleteGeminiApiKey();
      return;
    }
    await _storage.write(key: _geminiApiKeyKey, value: trimmed);
  }

  Future<void> deleteGeminiApiKey() async {
    await _storage.delete(key: _geminiApiKeyKey);
  }
}
