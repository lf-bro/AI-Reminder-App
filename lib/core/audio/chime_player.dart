import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// Generates and plays a crisp harmonic dual-tone wake chime without requiring
/// external audio asset files.
class ChimePlayer {
  ChimePlayer() : _player = AudioPlayer();

  final AudioPlayer _player;
  Uint8List? _cachedWakeWav;

  Future<void> playWakeChime() async {
    try {
      _cachedWakeWav ??= _synthesizeWakeChimeWav();
      await _player.stop();
      await _player.play(BytesSource(_cachedWakeWav!, mimeType: 'audio/wav'));
    } catch (_) {
      // Graceful fallback to system feedback if audio hardware is busy
      await SystemSound.play(SystemSoundType.click);
    }
  }

  Future<void> dispose() async {
    await _player.dispose();
  }

  /// Synthesizes a 280ms 16-bit PCM mono WAV (880 Hz -> 1318.5 Hz soft chime).
  Uint8List _synthesizeWakeChimeWav() {
    const sampleRate = 22050;
    const durationMs = 280;
    const numSamples = (sampleRate * durationMs) ~/ 1000;
    const dataSize = numSamples * 2;
    const fileSize = 44 + dataSize;

    final buffer = ByteData(fileSize);
    var offset = 0;

    void writeAscii(String s) {
      for (var i = 0; i < s.length; i++) {
        buffer.setUint8(offset++, s.codeUnitAt(i));
      }
    }

    // RIFF WAV header
    writeAscii('RIFF');
    buffer.setUint32(offset, fileSize - 8, Endian.little);
    offset += 4;
    writeAscii('WAVE');
    writeAscii('fmt ');
    buffer.setUint32(offset, 16, Endian.little); // PCM chunk size
    offset += 4;
    buffer.setUint16(offset, 1, Endian.little); // PCM format
    offset += 2;
    buffer.setUint16(offset, 1, Endian.little); // Mono
    offset += 2;
    buffer.setUint32(offset, sampleRate, Endian.little);
    offset += 4;
    buffer.setUint32(offset, sampleRate * 2, Endian.little); // Byte rate
    offset += 4;
    buffer.setUint16(offset, 2, Endian.little); // Block align
    offset += 2;
    buffer.setUint16(offset, 16, Endian.little); // Bits per sample
    offset += 2;
    writeAscii('data');
    buffer.setUint32(offset, dataSize, Endian.little);
    offset += 4;

    final splitIndex = (numSamples * 0.42).round();
    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final isSecondTone = i >= splitIndex;
      final localT = isSecondTone ? (i - splitIndex) / sampleRate : t;
      final freq = isSecondTone ? 1318.51 : 880.0; // A5 -> E6 fifth interval

      final attack = math.min(1.0, localT / 0.012);
      final decay = math.exp(-localT * (isSecondTone ? 11.0 : 14.0));
      final fundamental = math.sin(2 * math.pi * freq * localT);
      final overtone = 0.22 * math.sin(2 * math.pi * freq * 2 * localT);
      final sample = (attack * decay * (fundamental + overtone) * 0.42)
          .clamp(-1.0, 1.0);

      buffer.setInt16(offset, (sample * 32767).round(), Endian.little);
      offset += 2;
    }

    return buffer.buffer.asUint8List();
  }
}
