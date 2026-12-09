import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';

class StoredGemmaModelInfo {
  const StoredGemmaModelInfo({
    required this.exists,
    required this.path,
    required this.fileName,
    required this.sizeBytes,
  });

  final bool exists;
  final String? path;
  final String? fileName;
  final int sizeBytes;

  String get formattedSize {
    if (!exists || sizeBytes <= 0) return 'Not installed';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (sizeBytes >= gb) {
      return '${(sizeBytes / gb).toStringAsFixed(2)} GB';
    }
    return '${(sizeBytes / mb).toStringAsFixed(1)} MB';
  }
}

class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.bytesReceived,
    required this.totalBytes,
    required this.isCompleted,
    this.savedPath,
  });

  final int bytesReceived;
  final int totalBytes;
  final bool isCompleted;
  final String? savedPath;

  double? get progress =>
      totalBytes > 0 ? (bytesReceived / totalBytes).clamp(0.0, 1.0) : null;
}

/// Manages local `.litertlm` / `.task` model storage for Gemma 4 E2B inside
/// the app's private documents directory (Android/iOS only).
class GemmaModelManager {
  Future<Directory> _modelsDirectory() async {
    final appDocs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDocs.path, 'models'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<StoredGemmaModelInfo> inspectModel(String? configuredPath) async {
    if (kIsWeb) {
      return const StoredGemmaModelInfo(
        exists: false,
        path: null,
        fileName: null,
        sizeBytes: 0,
      );
    }

    if (configuredPath != null && configuredPath.isNotEmpty) {
      final file = File(configuredPath);
      if (await file.exists()) {
        final size = await file.length();
        return StoredGemmaModelInfo(
          exists: size > 0,
          path: file.path,
          fileName: p.basename(file.path),
          sizeBytes: size,
        );
      }
    }

    final dir = await _modelsDirectory();
    final entities = await dir.list().toList();
    for (final entity in entities) {
      if (entity is File && _isSupportedExtension(entity.path)) {
        final size = await entity.length();
        if (size > 0) {
          return StoredGemmaModelInfo(
            exists: true,
            path: entity.path,
            fileName: p.basename(entity.path),
            sizeBytes: size,
          );
        }
      }
    }

    return const StoredGemmaModelInfo(
      exists: false,
      path: null,
      fileName: null,
      sizeBytes: 0,
    );
  }

  /// Opens the platform file picker and imports a `.litertlm` or `.task` model
  /// into persistent app storage so the native LiteRT-LM runtime can mmap it.
  Future<StoredGemmaModelInfo?> pickAndImportModelFile() async {
    if (kIsWeb) {
      throw UnsupportedError(
        'On-device Gemma 4 E2B (.litertlm) requires Android or iOS. Use Cloud Gemini API on Web.',
      );
    }

    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;

    final picked = files.first;
    final sourcePath = picked.path;
    if (sourcePath == null) return null;

    if (!_isSupportedExtension(sourcePath)) {
      throw const FormatException(
        'Please select a valid .litertlm or .task Gemma model bundle.',
      );
    }

    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw const FileSystemException('Selected model file does not exist.');
    }

    final modelsDir = await _modelsDirectory();
    final destFileName = p.basename(sourcePath);
    final destPath = p.join(modelsDir.path, destFileName);

    if (p.normalize(sourcePath) != p.normalize(destPath)) {
      await sourceFile.copy(destPath);
    }

    final size = await File(destPath).length();
    return StoredGemmaModelInfo(
      exists: size > 0,
      path: destPath,
      fileName: destFileName,
      sizeBytes: size,
    );
  }

  /// Streams a `.litertlm` model download directly into app storage.
  Stream<ModelDownloadProgress> downloadModel({
    required Uri url,
    String fileName = AppConstants.defaultGemmaModelFileName,
  }) async* {
    if (kIsWeb) {
      throw UnsupportedError(
        'On-device Gemma 4 E2B model downloads require Android or iOS.',
      );
    }
    if (url.scheme != 'https' || url.host.isEmpty) {
      throw ArgumentError.value(url, 'url', 'A valid HTTPS URL is required.');
    }

    final modelsDir = await _modelsDirectory();
    final sanitizedName = p.basename(fileName).isEmpty
        ? AppConstants.defaultGemmaModelFileName
        : p.basename(fileName);
    final targetPath = p.join(modelsDir.path, sanitizedName);
    final tempPath = '$targetPath.part';

    final client = http.Client();
    IOSink? sink;
    var downloadCompleted = false;
    try {
      final request = http.Request('GET', url);
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Model download failed with HTTP ${response.statusCode}.',
          uri: url,
        );
      }

      final totalBytes = response.contentLength ?? 0;
      var received = 0;

      final tempFile = File(tempPath);
      sink = tempFile.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        yield ModelDownloadProgress(
          bytesReceived: received,
          totalBytes: totalBytes,
          isCompleted: false,
        );
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final finalFile = File(targetPath);
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await tempFile.rename(targetPath);
      downloadCompleted = true;

      yield ModelDownloadProgress(
        bytesReceived: received,
        totalBytes: totalBytes > 0 ? totalBytes : received,
        isCompleted: true,
        savedPath: targetPath,
      );
    } finally {
      await sink?.close();
      if (!downloadCompleted) {
        final partial = File(tempPath);
        if (await partial.exists()) {
          await partial.delete();
        }
      }
      client.close();
    }
  }

  Future<void> deleteModel(String? path) async {
    if (kIsWeb || path == null || path.isEmpty) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  bool _isSupportedExtension(String path) {
    final ext = p.extension(path).toLowerCase();
    return ext == '.litertlm' || ext == '.task';
  }
}
