import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../core/audio/chime_player.dart';
import '../../../core/notifications/notification_service.dart';
import '../../ai_engine/domain/ai_intent_engine.dart';
import '../../ai_engine/presentation/ai_engine_provider.dart';
import '../../reminders/domain/ai_intent_result.dart';
import '../../reminders/domain/reminder_item.dart';
import '../../reminders/presentation/reminders_provider.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_provider.dart';
import '../data/foreground_voice_service.dart';
import '../data/wake_word_detector.dart';
import 'voice_pipeline_state.dart';

final voicePipelineProvider =
    StateNotifierProvider<VoicePipelineController, VoicePipelineState>(
  (ref) => VoicePipelineController(ref),
);

/// Finite State Machine orchestrating the zero-touch hands-free pipeline:
/// Passive Wake Loop -> Wake Trigger (Chime) -> Active STT -> AI Intent Engine ->
/// SQLite/Web Storage + Exact Local Notification -> TTS Confirmation -> Passive Loop.
class VoicePipelineController extends StateNotifier<VoicePipelineState> {
  VoicePipelineController(this._ref) : super(VoicePipelineState.initial()) {
    _chimePlayer = ChimePlayer();
    _speech = SpeechToText();
    _tts = FlutterTts();
    _bindListeners();
    unawaited(_bootstrap());
  }

  final Ref _ref;
  late final ChimePlayer _chimePlayer;
  late final SpeechToText _speech;
  late final FlutterTts _tts;

  bool _speechInitialized = false;
  bool _ttsInitialized = false;
  bool _disposed = false;
  int _sessionEpoch = 0;
  String _activeCapturedText = '';
  Timer? _restartTimer;
  Timer? _activeSilenceTimer;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  AppSettings get _settings =>
      _ref.read(settingsProvider).valueOrNull ?? AppSettings.defaults();

  void _bindListeners() {
    _ref.listen<AsyncValue<AppSettings>>(settingsProvider, (prev, next) {
      final prevSettings = prev?.valueOrNull;
      final nextSettings = next.valueOrNull;
      if (nextSettings == null) return;

      _updateEngineLabel(nextSettings);

      if (prevSettings != null &&
          prevSettings.ttsSpeechRate != nextSettings.ttsSpeechRate) {
        unawaited(_tts.setSpeechRate(nextSettings.ttsSpeechRate));
      }

      if (prevSettings != null &&
          prevSettings.alwaysOnWakeEnabled !=
              nextSettings.alwaysOnWakeEnabled) {
        if (nextSettings.alwaysOnWakeEnabled) {
          unawaited(startHandsFreeMode());
        } else {
          unawaited(pauseHandsFreeMode());
        }
      }
    });

    ForegroundVoiceService.instance.addDataCallback(_onForegroundServiceEvent);
  }

  void _onForegroundServiceEvent(Object data) {
    if (data is Map && data['event'] == 'notification_button') {
      if (data['buttonId'] == 'pause_listening') {
        unawaited(pauseHandsFreeMode());
      }
    }
  }

  void _updateEngineLabel(AppSettings settings) {
    final label = switch (settings.engineMode) {
      AIEngineMode.cloudGemini => 'Cloud · ${settings.geminiModel}',
      AIEngineMode.onDeviceGemma => 'On-Device · Gemma 4 E2B',
    };
    state = state.copyWith(activeEngineLabel: label);
  }

  Future<void> _bootstrap() async {
    _updateEngineLabel(_settings);
    await _initTts();

    if (kIsWeb) {
      // Browsers require a user click before activating microphone capture.
      if (_disposed) return;
      state = state.copyWith(
        micPermissionGranted: true,
        foregroundServiceRunning: false,
        statusMessage: 'Tap orb to speak or start browser listening',
      );
      return;
    }

    final micStatus = await Permission.microphone.status;
    final fgRunning = await ForegroundVoiceService.instance.isRunning();
    if (_disposed) return;

    state = state.copyWith(
      micPermissionGranted: micStatus.isGranted,
      foregroundServiceRunning: fgRunning,
    );

    if (micStatus.isGranted && _settings.alwaysOnWakeEnabled) {
      await startHandsFreeMode();
    }
  }

  Future<void> _initTts() async {
    if (_ttsInitialized) return;
    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(_settings.ttsSpeechRate);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(true);
      _ttsInitialized = true;
    } catch (e) {
      debugPrint('TTS initialization warning: $e');
    }
  }

  Future<bool> ensurePermissions() async {
    if (kIsWeb) {
      state = state.copyWith(micPermissionGranted: true);
      return true;
    }

    final micResult = await Permission.microphone.request();
    await NotificationService.instance.requestPermissions();

    final granted = micResult.isGranted;
    state = state.copyWith(micPermissionGranted: granted);
    if (!granted) {
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'Microphone permission required for voice commands',
        errorMessage:
            'Microphone access was denied. Enable it in system settings to use hands-free mode.',
      );
    }
    return granted;
  }

  Future<bool> _ensureSpeechInitialized() async {
    if (_speechInitialized) return true;
    try {
      _speechInitialized = await _speech.initialize(
        onStatus: _handleSpeechStatus,
        onError: _handleSpeechError,
        finalTimeout: const Duration(milliseconds: 1200),
      );
      if (!_speechInitialized) {
        state = state.copyWith(
          phase: VoiceAssistantPhase.error,
          statusMessage: 'Speech recognizer unavailable on this device',
          errorMessage: kIsWeb
              ? 'Web Speech API is unavailable or microphone access was blocked in this browser. Use "Type Command" instead.'
              : 'Speech recognition could not be initialized. Check Google Speech Services / Siri dictation.',
        );
      }
      return _speechInitialized;
    } catch (e) {
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'Speech initialization failed',
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  /// Starts continuous passive wake-word listening + Android foreground service.
  Future<void> startHandsFreeMode() async {
    if (_disposed) return;
    if (!await ensurePermissions()) return;
    if (!await _ensureSpeechInitialized()) return;

    if (_isAndroid && _settings.foregroundServiceEnabled) {
      final started = await ForegroundVoiceService.instance.start(
        wakePhrase: _settings.wakePhrase,
      );
      state = state.copyWith(foregroundServiceRunning: started);
    }

    await _startPassiveLoop();
  }

  /// Pauses wake-word listening and stops the foreground service.
  Future<void> pauseHandsFreeMode() async {
    _sessionEpoch++;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _speech.cancel();
    await ForegroundVoiceService.instance.stop();
    if (_disposed) return;

    state = state.copyWith(
      phase: VoiceAssistantPhase.idle,
      soundLevel: 0.0,
      foregroundServiceRunning: false,
      statusMessage: 'Hands-free paused · Tap orb to speak',
      clearErrorMessage: true,
    );
  }

  Future<void> onVoiceOrbTapped() async {
    if (state.phase == VoiceAssistantPhase.activeListening) {
      await finishActiveListeningNow();
      return;
    }
    if (state.phase == VoiceAssistantPhase.speaking) {
      await _tts.stop();
      await _resumePostAction();
      return;
    }
    if (state.phase == VoiceAssistantPhase.thinking) {
      return;
    }
    await triggerManualCommand();
  }

  Future<void> triggerManualCommand() async {
    if (_disposed) return;
    if (!await ensurePermissions()) return;
    if (!await _ensureSpeechInitialized()) return;

    await _enterWakeTriggeredThenActive(trailingCommand: '');
  }

  /// Processes a typed command through the exact same AI -> DB -> Notification -> TTS pipeline.
  Future<void> submitTextCommand(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    _sessionEpoch++;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    if (_speechInitialized) {
      await _speech.cancel();
    }

    state = state.copyWith(
      liveTranscript: trimmed,
      clearErrorMessage: true,
    );
    await _processTranscript(trimmed);
  }

  Future<void> finishActiveListeningNow() async {
    if (state.phase != VoiceAssistantPhase.activeListening) return;
    _activeSilenceTimer?.cancel();
    await _speech.stop();
    final captured = _activeCapturedText.trim();
    if (captured.isNotEmpty) {
      await _processTranscript(captured);
    } else {
      await _resumePostAction();
    }
  }

  Future<void> testTtsVoice() async {
    await _initTts();
    final previousPhase = state.phase;
    _sessionEpoch++;
    if (_speechInitialized) {
      await _speech.cancel();
    }
    state = state.copyWith(
      phase: VoiceAssistantPhase.speaking,
      statusMessage: 'Testing voice confirmation...',
    );
    await _tts.setSpeechRate(_settings.ttsSpeechRate);
    await _tts.speak(
      'Hi! I am Nova, ready to capture your notes and reminders hands-free.',
    );
    if (_disposed) return;
    if (!kIsWeb &&
        (previousPhase == VoiceAssistantPhase.passiveListening ||
            _settings.alwaysOnWakeEnabled)) {
      await _startPassiveLoop();
    } else {
      state = state.copyWith(
        phase: VoiceAssistantPhase.idle,
        statusMessage: 'Tap orb or use Type Command',
      );
    }
  }

  Future<void> _startPassiveLoop() async {
    if (_disposed) return;
    if (!_settings.alwaysOnWakeEnabled) {
      state = state.copyWith(
        phase: VoiceAssistantPhase.idle,
        soundLevel: 0.0,
        statusMessage: 'Tap orb to speak',
      );
      return;
    }

    final epoch = ++_sessionEpoch;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _speech.cancel();

    if (_disposed || epoch != _sessionEpoch) return;

    final wakeLabel = _formatWakePhrase(_settings.wakePhrase);
    state = state.copyWith(
      phase: VoiceAssistantPhase.passiveListening,
      soundLevel: 0.0,
      statusMessage: 'Listening for "$wakeLabel"...',
      clearErrorMessage: true,
    );

    if (_isAndroid && _settings.foregroundServiceEnabled) {
      unawaited(
        ForegroundVoiceService.instance.updateStatus(
          title: 'Nova Hands-Free Active',
          text: 'Listening for "$wakeLabel"...',
        ),
      );
    }

    try {
      await _speech.listen(
        onResult: (result) => _onPassiveResult(result, epoch),
        onSoundLevelChange: (level) => _onSoundLevel(level, epoch),
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.confirmation,
          partialResults: true,
          cancelOnError: false,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      debugPrint('Passive listen start error: $e');
      _schedulePassiveRestart(epoch, delayMs: 900);
    }
  }

  void _onPassiveResult(SpeechRecognitionResult result, int epoch) {
    if (_disposed || epoch != _sessionEpoch) return;
    if (state.phase != VoiceAssistantPhase.passiveListening) return;

    final words = result.recognizedWords.trim();
    if (words.isEmpty) return;

    final match = WakeWordDetector.match(
      transcript: words,
      wakePhrase: _settings.wakePhrase,
      sensitivity: _settings.wakeSensitivity,
    );

    if (match.matched) {
      if (result.finalResult && match.trailingCommand.split(' ').length >= 3) {
        unawaited(_handleDirectWakeWithCommand(match.trailingCommand));
      } else {
        unawaited(
          _enterWakeTriggeredThenActive(trailingCommand: match.trailingCommand),
        );
      }
    }
  }

  Future<void> _handleDirectWakeWithCommand(String command) async {
    _sessionEpoch++;
    _restartTimer?.cancel();
    await _speech.cancel();
    if (_disposed) return;

    state = state.copyWith(
      phase: VoiceAssistantPhase.wakeTriggered,
      liveTranscript: command,
      statusMessage: 'Wake phrase detected!',
    );
    await _chimePlayer.playWakeChime();
    await _processTranscript(command);
  }

  Future<void> _enterWakeTriggeredThenActive({
    required String trailingCommand,
  }) async {
    final epoch = ++_sessionEpoch;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _speech.cancel();
    if (_disposed || epoch != _sessionEpoch) return;

    _activeCapturedText = trailingCommand;
    state = state.copyWith(
      phase: VoiceAssistantPhase.wakeTriggered,
      liveTranscript: trailingCommand,
      soundLevel: 0.4,
      statusMessage: 'Yes? Listening...',
      clearErrorMessage: true,
      clearLastIntentResult: true,
    );

    await _chimePlayer.playWakeChime();
    await Future<void>.delayed(const Duration(milliseconds: 240));
    if (_disposed || epoch != _sessionEpoch) return;

    await _startActiveListening(epoch);
  }

  Future<void> _startActiveListening(int epoch) async {
    if (_disposed || epoch != _sessionEpoch) return;

    state = state.copyWith(
      phase: VoiceAssistantPhase.activeListening,
      statusMessage: 'Speak your note or reminder...',
    );

    if (_isAndroid && _settings.foregroundServiceEnabled) {
      unawaited(
        ForegroundVoiceService.instance.updateStatus(
          title: 'Nova is listening',
          text: 'Capturing your voice command...',
        ),
      );
    }

    _activeSilenceTimer?.cancel();
    _activeSilenceTimer = Timer(const Duration(seconds: 12), () {
      if (_disposed || epoch != _sessionEpoch) return;
      if (state.phase == VoiceAssistantPhase.activeListening) {
        unawaited(finishActiveListeningNow());
      }
    });

    try {
      await _speech.listen(
        onResult: (result) => _onActiveResult(result, epoch),
        onSoundLevelChange: (level) => _onSoundLevel(level, epoch),
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: false,
          listenFor: const Duration(seconds: 25),
          pauseFor: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'Could not start speech capture',
        errorMessage: e.toString(),
      );
    }
  }

  void _onActiveResult(SpeechRecognitionResult result, int epoch) {
    if (_disposed || epoch != _sessionEpoch) return;
    if (state.phase != VoiceAssistantPhase.activeListening) return;

    var captured = result.recognizedWords.trim();
    if (captured.isEmpty) return;

    final match = WakeWordDetector.match(
      transcript: captured,
      wakePhrase: _settings.wakePhrase,
      sensitivity: _settings.wakeSensitivity,
    );
    if (match.matched && match.trailingCommand.isNotEmpty) {
      captured = match.trailingCommand;
    }

    _activeCapturedText = captured;
    state = state.copyWith(liveTranscript: captured);

    _activeSilenceTimer?.cancel();
    _activeSilenceTimer = Timer(const Duration(milliseconds: 2400), () {
      if (_disposed || epoch != _sessionEpoch) return;
      if (state.phase == VoiceAssistantPhase.activeListening) {
        unawaited(finishActiveListeningNow());
      }
    });

    if (result.finalResult) {
      _activeSilenceTimer?.cancel();
      unawaited(_processTranscript(captured));
    }
  }

  Future<void> _processTranscript(String transcript) async {
    final epoch = ++_sessionEpoch;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    if (_speechInitialized) {
      await _speech.cancel();
    }
    if (_disposed || epoch != _sessionEpoch) return;

    final engine = _ref.read(activeAIEngineProvider);
    state = state.copyWith(
      phase: VoiceAssistantPhase.thinking,
      soundLevel: 0.0,
      liveTranscript: transcript,
      statusMessage: 'Analyzing with ${engine.displayName}...',
      clearErrorMessage: true,
    );

    try {
      final repo = _ref.read(reminderRepositoryProvider);
      final activeReminders = await repo.findActiveReminders();

      final result = await engine.parseIntent(
        transcript: transcript,
        now: DateTime.now(),
        timeZoneName: NotificationService.instance.localTimeZoneName,
        activeReminders: activeReminders,
      );

      if (_disposed || epoch != _sessionEpoch) return;

      var spokenText = result.spokenConfirmation;

      switch (result.intent) {
        case AIIntentType.createNoteWithReminder:
        case AIIntentType.createNoteOnly:
          await _ref.read(remindersProvider.notifier).createFromIntent(
                result: result,
                rawTranscript: transcript,
              );
          break;
        case AIIntentType.queryReminders:
          spokenText = _buildQuerySpeechResponse(result, activeReminders);
          break;
        case AIIntentType.unknown:
          break;
      }

      if (_disposed || epoch != _sessionEpoch) return;

      final finalResult = AIIntentResult(
        intent: result.intent,
        title: result.title,
        noteBody: result.noteBody,
        reminderDatetimeIso: result.reminderDatetimeIso,
        parsedLocalDateTime: result.parsedLocalDateTime,
        recurrence: result.recurrence,
        priority: result.priority,
        spokenConfirmation: spokenText,
        engineUsed: result.engineUsed,
      );

      state = state.copyWith(
        phase: VoiceAssistantPhase.speaking,
        lastIntentResult: finalResult,
        statusMessage: spokenText,
      );

      await _initTts();
      await _tts.setSpeechRate(_settings.ttsSpeechRate);
      await _tts.speak(spokenText);

      if (_disposed || epoch != _sessionEpoch) return;
      await _resumePostAction();
    } on AIEngineException catch (e) {
      if (_disposed || epoch != _sessionEpoch) return;
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'AI engine error',
        errorMessage: e.message,
      );
      await _initTts();
      await _tts.speak(e.message);
      if (_disposed || epoch != _sessionEpoch) return;
      if (!kIsWeb && _settings.alwaysOnWakeEnabled) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (_disposed || epoch != _sessionEpoch) return;
        await _startPassiveLoop();
      }
    } catch (e) {
      if (_disposed || epoch != _sessionEpoch) return;
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'Unexpected processing error',
        errorMessage: e.toString(),
      );
    }
  }

  String _buildQuerySpeechResponse(
    AIIntentResult aiResult,
    List<ReminderItem> activeReminders,
  ) {
    if (aiResult.spokenConfirmation.trim().isNotEmpty &&
        activeReminders.isNotEmpty) {
      return aiResult.spokenConfirmation;
    }
    if (activeReminders.isEmpty) {
      return 'You have no active reminders or notes right now.';
    }
    final top = activeReminders.take(3).map((r) => r.title).join(', ');
    return 'You have ${activeReminders.length} active items, including $top.';
  }

  Future<void> _resumePostAction() async {
    if (_disposed) return;
    if (!kIsWeb && _settings.alwaysOnWakeEnabled && state.micPermissionGranted) {
      await _startPassiveLoop();
    } else {
      state = state.copyWith(
        phase: VoiceAssistantPhase.idle,
        soundLevel: 0.0,
        statusMessage: 'Done · Tap orb to speak again',
      );
    }
  }

  void _onSoundLevel(double level, int epoch) {
    if (_disposed || epoch != _sessionEpoch) return;
    final normalized = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
    state = state.copyWith(soundLevel: normalized);
  }

  void _handleSpeechStatus(String status) {
    if (_disposed) return;
    final currentEpoch = _sessionEpoch;
    if (status == 'done' || status == 'notListening') {
      if (state.phase == VoiceAssistantPhase.passiveListening) {
        _schedulePassiveRestart(currentEpoch, delayMs: 350);
      } else if (state.phase == VoiceAssistantPhase.activeListening) {
        final captured = _activeCapturedText.trim();
        if (captured.isNotEmpty) {
          unawaited(_processTranscript(captured));
        } else {
          unawaited(_resumePostAction());
        }
      }
    }
  }

  void _handleSpeechError(SpeechRecognitionError error) {
    if (_disposed) return;
    final currentEpoch = _sessionEpoch;
    debugPrint('STT error (${error.errorMsg}, permanent=${error.permanent})');

    if (state.phase == VoiceAssistantPhase.passiveListening) {
      final delay = error.permanent ? 1200 : 400;
      _schedulePassiveRestart(currentEpoch, delayMs: delay);
      return;
    }

    if (state.phase == VoiceAssistantPhase.activeListening) {
      final captured = _activeCapturedText.trim();
      if (captured.isNotEmpty) {
        unawaited(_processTranscript(captured));
      } else {
        unawaited(_resumePostAction());
      }
    }
  }

  void _schedulePassiveRestart(int epoch, {int delayMs = 350}) {
    _restartTimer?.cancel();
    _restartTimer = Timer(Duration(milliseconds: delayMs), () {
      if (_disposed || epoch != _sessionEpoch) return;
      if (state.phase == VoiceAssistantPhase.passiveListening) {
        unawaited(_startPassiveLoop());
      }
    });
  }

  String _formatWakePhrase(String phrase) {
    return phrase
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  @override
  void dispose() {
    _disposed = true;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    ForegroundVoiceService.instance.removeDataCallback(
      _onForegroundServiceEvent,
    );
    if (_speechInitialized) {
      unawaited(_speech.cancel());
    }
    unawaited(_tts.stop());
    unawaited(_chimePlayer.dispose());
    super.dispose();
  }
}
