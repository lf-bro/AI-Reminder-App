import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
/// SQLite/Web Storage + Exact Local Notification -> TTS Confirmation -> Passive Loop,
/// plus automatic voice narration when scheduled reminders become due.
class VoicePipelineController extends StateNotifier<VoicePipelineState> {
  VoicePipelineController(this._ref) : super(VoicePipelineState.initial()) {
    _chimePlayer = ChimePlayer();
    _speech = SpeechToText();
    _tts = FlutterTts();
    _bindListeners();
    unawaited(_bootstrap());
  }

  static const String _announcedPrefsKey = 'nova_announced_reminders_v1';
  static const int _maxPassiveClientRetries = 5;

  final Ref _ref;
  late final ChimePlayer _chimePlayer;
  late final SpeechToText _speech;
  late final FlutterTts _tts;

  bool _speechInitialized = false;
  bool _ttsInitialized = false;
  bool _disposed = false;
  bool _isCancellingSpeech = false;
  bool _isNarratingDueReminder = false;
  int _passiveClientErrorRetries = 0;
  int _sessionEpoch = 0;
  String _activeCapturedText = '';

  Timer? _restartTimer;
  Timer? _activeSilenceTimer;
  Timer? _dueExactTimer;
  Timer? _duePollTimer;
  StreamSubscription<String>? _notificationTapSub;

  final Set<String> _announcedKeys = <String>{};
  final Queue<ReminderItem> _pendingDueQueue = Queue<ReminderItem>();

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  AppSettings get _settings =>
      _ref.read(settingsProvider).value ?? AppSettings.defaults();

  double get _effectiveTtsRate => kIsWeb
      ? (_settings.ttsSpeechRate * 2.0).clamp(0.7, 1.8)
      : _settings.ttsSpeechRate;

  void _bindListeners() {
    _ref.listen<AsyncValue<AppSettings>>(settingsProvider, (prev, next) {
      final prevSettings = prev?.value;
      final nextSettings = next.value;
      if (nextSettings == null) return;

      _updateEngineLabel(nextSettings);

      if (prevSettings != null &&
          prevSettings.ttsSpeechRate != nextSettings.ttsSpeechRate) {
        unawaited(_tts.setSpeechRate(_effectiveTtsRate));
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

      if (prevSettings != null &&
          prevSettings.foregroundServiceEnabled !=
              nextSettings.foregroundServiceEnabled) {
        unawaited(_syncForegroundService(nextSettings));
      }
    });

    _ref.listen<AsyncValue<List<ReminderItem>>>(remindersProvider, (_, next) {
      final items = next.value;
      if (items != null) {
        _scheduleNextDueTimer(items);
        unawaited(_checkDueReminders(items));
      }
    });

    _notificationTapSub = NotificationService.instance.onNotificationTap.listen(
      (reminderId) {
        final items = _ref.read(remindersProvider).value ?? const [];
        final match = items.where((r) => r.id == reminderId).firstOrNull;
        if (match != null) {
          unawaited(narrateReminderNow(match));
        }
      },
    );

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
    await _loadAnnouncedKeys();
    await _initTts();

    _duePollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      final items = _ref.read(remindersProvider).value;
      if (items != null) {
        unawaited(_checkDueReminders(items));
      }
    });

    final initialItems = _ref.read(remindersProvider).value;
    if (initialItems != null) {
      _scheduleNextDueTimer(initialItems);
      unawaited(_checkDueReminders(initialItems));
    }

    if (kIsWeb) {
      if (_disposed) return;
      state = state.copyWith(
        micPermissionGranted: true,
        foregroundServiceRunning: false,
      );
      if (_settings.alwaysOnWakeEnabled) {
        await startHandsFreeMode();
      } else {
        state = state.copyWith(
          phase: VoiceAssistantPhase.idle,
          statusMessage: 'Hands-free paused · Tap orb to speak',
        );
      }
      return;
    }

    final micStatus = await Permission.microphone.status;
    final fgRunning = await ForegroundVoiceService.instance.isRunning();
    if (_disposed) return;

    state = state.copyWith(
      micPermissionGranted: micStatus.isGranted,
      micPermissionNeedsSettings:
          micStatus.isPermanentlyDenied || micStatus.isRestricted,
      foregroundServiceRunning: fgRunning,
    );

    if (_settings.alwaysOnWakeEnabled) {
      await startHandsFreeMode();
    }
  }

  Future<void> _loadAnnouncedKeys() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_announcedPrefsKey) ?? const [];
      _announcedKeys.addAll(saved);
    } catch (_) {
      // Non-fatal
    }
  }

  Future<void> _persistAnnouncedKey(String key) async {
    _announcedKeys.add(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _announcedKeys.toList();
      final trimmed = list.length > 200
          ? list.sublist(list.length - 200)
          : list;
      await prefs.setStringList(_announcedPrefsKey, trimmed);
    } catch (_) {
      // Non-fatal
    }
  }

  Future<void> _initTts() async {
    if (_ttsInitialized) return;
    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(_effectiveTtsRate);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(true);
      _ttsInitialized = true;
    } catch (e) {
      debugPrint('TTS initialization warning: $e');
    }
  }

  /// Speaks [text] with timeout protection so Web SpeechSynthesis errors
  /// cannot leave `await _tts.speak(...)` hanging.
  Future<void> _speakSafely(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    await _initTts();
    try {
      if (kIsWeb) {
        await _tts.setLanguage('en-US');
      }
      await _tts.setSpeechRate(_effectiveTtsRate);
      final maxSeconds = math.max(8, (trimmed.length / 7).ceil() + 5);
      await _tts
          .speak(trimmed)
          .timeout(
            Duration(seconds: maxSeconds),
            onTimeout: () async {
              await _tts.stop();
              return 0;
            },
          );
    } catch (e) {
      debugPrint('TTS speak error: $e');
      try {
        await _tts.stop();
      } catch (_) {}
    }
  }

  String _occurrenceKey(ReminderItem item) {
    final ms = item.reminderAt?.millisecondsSinceEpoch ?? 0;
    return '${item.id}_$ms';
  }

  void _scheduleNextDueTimer(List<ReminderItem> items) {
    _dueExactTimer?.cancel();
    final now = DateTime.now();
    ReminderItem? nextItem;

    for (final item in items) {
      if (item.isCompleted || item.reminderAt == null) continue;
      if (_announcedKeys.contains(_occurrenceKey(item))) continue;
      final due = item.reminderAt!;
      if (due.isAfter(now)) {
        if (nextItem == null || due.isBefore(nextItem.reminderAt!)) {
          nextItem = item;
        }
      }
    }

    if (nextItem == null) return;
    final delay = nextItem.reminderAt!.difference(now);
    // Avoid huge 32-bit timer overflow; poll timer handles multi-day waits.
    if (delay > const Duration(hours: 12)) return;

    final target = nextItem;
    _dueExactTimer = Timer(delay + const Duration(milliseconds: 250), () {
      if (_disposed) return;
      final latest = _ref.read(remindersProvider).value ?? [target];
      unawaited(_checkDueReminders(latest));
    });
  }

  Future<void> _checkDueReminders(List<ReminderItem> items) async {
    if (_disposed) return;
    final now = DateTime.now();

    for (final item in items) {
      if (item.isCompleted || item.reminderAt == null) continue;
      final due = item.reminderAt!;
      final key = _occurrenceKey(item);
      if (_announcedKeys.contains(key)) continue;

      if (!due.isAfter(now)) {
        final age = now.difference(due);
        // Narrate if it just became due (or became due within the last 30 mins).
        // Older stale reminders are marked announced so startup never spams.
        if (age <= const Duration(minutes: 30)) {
          await _persistAnnouncedKey(key);
          _pendingDueQueue.add(item);
        } else {
          await _persistAnnouncedKey(key);
        }
      }
    }

    if (!_isNarratingDueReminder && _pendingDueQueue.isNotEmpty) {
      unawaited(_drainDueNarrationQueue());
    }
  }

  Future<void> _drainDueNarrationQueue() async {
    if (_disposed || _isNarratingDueReminder) return;
    // Wait briefly if user is mid-command so we don't interrupt active speech.
    if (state.phase == VoiceAssistantPhase.activeListening ||
        state.phase == VoiceAssistantPhase.thinking) {
      return;
    }

    _isNarratingDueReminder = true;
    try {
      while (_pendingDueQueue.isNotEmpty && !_disposed) {
        final dueItem = _pendingDueQueue.removeFirst();
        await _narrateSingleReminder(dueItem);
      }
    } finally {
      _isNarratingDueReminder = false;
      if (!_disposed) {
        final items = _ref.read(remindersProvider).value;
        if (items != null) _scheduleNextDueTimer(items);
        await _resumePostAction();
      }
    }
  }

  /// Immediately narrates [item] aloud using TTS (used both when due and
  /// when tapping the speaker button on a reminder card or notification).
  Future<void> narrateReminderNow(ReminderItem item) async {
    if (_disposed) return;
    _pendingDueQueue.add(item);
    if (!_isNarratingDueReminder) {
      await _drainDueNarrationQueue();
    }
  }

  Future<void> _narrateSingleReminder(ReminderItem item) async {
    final epoch = ++_sessionEpoch;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _safeCancelSpeech();
    if (_disposed || epoch != _sessionEpoch) return;

    final narrationText = _buildReminderNarrationText(item);

    state = state.copyWith(
      phase: VoiceAssistantPhase.speaking,
      activeDueReminder: item,
      liveTranscript: item.title,
      statusMessage: 'Reminder due: ${item.title}',
      clearErrorMessage: true,
    );

    if (_isAndroid && _settings.foregroundServiceEnabled) {
      unawaited(
        ForegroundVoiceService.instance.updateStatus(
          title: 'Reminder: ${item.title}',
          text: item.noteBody,
        ),
      );
    }

    await _chimePlayer.playWakeChime();
    await _speakSafely(narrationText);

    if (_disposed) return;

    // Advance recurring reminders to their next scheduled occurrence.
    if (item.recurrence != RecurrenceRule.none && item.reminderAt != null) {
      final nextTime = _advanceRecurrence(
        item.reminderAt!,
        item.recurrence,
        DateTime.now(),
      );
      await _ref
          .read(remindersProvider.notifier)
          .restoreItem(item.copyWith(reminderAt: nextTime));
    }

    state = state.copyWith(clearActiveDueReminder: true);
  }

  String _buildReminderNarrationText(ReminderItem item) {
    final title = item.title.trim();
    final body = item.noteBody.trim();
    if (body.isEmpty || body.toLowerCase() == title.toLowerCase()) {
      return 'Reminder: $title.';
    }
    return 'Reminder: $title. $body';
  }

  DateTime _advanceRecurrence(
    DateTime current,
    RecurrenceRule recurrence,
    DateTime now,
  ) {
    var next = current;
    var guard = 0;
    while (!next.isAfter(now) && guard < 400) {
      guard++;
      next = switch (recurrence) {
        RecurrenceRule.daily => next.add(const Duration(days: 1)),
        RecurrenceRule.weekly => next.add(const Duration(days: 7)),
        RecurrenceRule.monthly => DateTime(
          next.year,
          next.month + 1,
          next.day,
          next.hour,
          next.minute,
          next.second,
        ),
        RecurrenceRule.none => next,
      };
    }
    return next;
  }

  Future<bool> ensurePermissions() async {
    if (kIsWeb) {
      state = state.copyWith(micPermissionGranted: true);
      return true;
    }

    var micResult = await Permission.microphone.status;
    if (micResult.isDenied) {
      micResult = await Permission.microphone.request();
    }
    await NotificationService.instance.requestPermissions();

    final granted = micResult.isGranted;
    final needsSettings =
        micResult.isPermanentlyDenied || micResult.isRestricted;
    state = state.copyWith(
      micPermissionGranted: granted,
      micPermissionNeedsSettings: needsSettings,
    );
    if (!granted) {
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: needsSettings
            ? 'Microphone blocked · Allow access in app settings'
            : 'Microphone permission required for voice commands',
        errorMessage: needsSettings
            ? 'Microphone access is blocked. Allow it in app settings, then try again.'
            : 'Microphone access was denied. Allow it to use voice commands.',
      );
    }
    return granted;
  }

  Future<void> openMicrophoneSettings() async {
    final opened = await openAppSettings();
    if (!opened && !_disposed) {
      state = state.copyWith(
        statusMessage: 'Unable to open app settings',
        errorMessage: 'Open this app’s settings and allow microphone access.',
      );
    }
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
              ? 'Web Speech API is unavailable in this browser. Try Microsoft Edge or Chrome, or use "Type Command".'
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

  Future<void> _safeCancelSpeech() async {
    if (!_speechInitialized) return;
    _isCancellingSpeech = true;
    try {
      await _speech.cancel();
      if (kIsWeb) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    } finally {
      _isCancellingSpeech = false;
    }
  }

  /// Called when the user clicks anywhere in the browser if Web blocked
  /// microphone auto-start before a user gesture.
  Future<void> onBrowserUserGesture() async {
    if (_disposed || !state.needsUserGesture) return;
    if (!_settings.alwaysOnWakeEnabled) return;
    state = state.copyWith(needsUserGesture: false);
    await startHandsFreeMode();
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

  Future<void> _syncForegroundService(AppSettings settings) async {
    if (!_isAndroid) return;

    final service = ForegroundVoiceService.instance;
    if (settings.foregroundServiceEnabled && settings.alwaysOnWakeEnabled) {
      final started = await service.start(wakePhrase: settings.wakePhrase);
      if (!_disposed) {
        state = state.copyWith(foregroundServiceRunning: started);
      }
    } else {
      await service.stop();
      if (!_disposed) {
        state = state.copyWith(foregroundServiceRunning: false);
      }
    }
  }

  /// Pauses wake-word listening and stops the foreground service.
  Future<void> pauseHandsFreeMode() async {
    _sessionEpoch++;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _safeCancelSpeech();
    await ForegroundVoiceService.instance.stop();
    if (_disposed) return;

    state = state.copyWith(
      phase: VoiceAssistantPhase.idle,
      soundLevel: 0.0,
      needsUserGesture: false,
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

    state = state.copyWith(needsUserGesture: false);
    await _enterWakeTriggeredThenActive(trailingCommand: '');
  }

  /// Processes a typed command through the exact same AI -> DB -> Notification -> TTS pipeline.
  Future<void> submitTextCommand(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    _sessionEpoch++;
    _restartTimer?.cancel();
    _activeSilenceTimer?.cancel();
    await _safeCancelSpeech();

    state = state.copyWith(liveTranscript: trimmed, clearErrorMessage: true);
    await _processTranscript(trimmed);
  }

  Future<void> finishActiveListeningNow() async {
    if (state.phase != VoiceAssistantPhase.activeListening) return;
    _activeSilenceTimer?.cancel();
    if (_speechInitialized) {
      await _speech.stop();
    }
    final captured = _activeCapturedText.trim();
    if (captured.isNotEmpty) {
      await _processTranscript(captured);
    } else {
      await _resumePostAction();
    }
  }

  Future<void> testTtsVoice() async {
    final previousPhase = state.phase;
    _sessionEpoch++;
    await _safeCancelSpeech();
    state = state.copyWith(
      phase: VoiceAssistantPhase.speaking,
      statusMessage: 'Testing voice confirmation...',
    );
    await _speakSafely(
      'Hi! I am Nova, ready to capture and narrate your reminders hands-free.',
    );
    if (_disposed) return;
    if (previousPhase == VoiceAssistantPhase.passiveListening ||
        _settings.alwaysOnWakeEnabled) {
      await _startPassiveLoop();
    } else {
      state = state.copyWith(
        phase: VoiceAssistantPhase.idle,
        statusMessage: 'Tap orb to speak',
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
    await _safeCancelSpeech();

    if (_disposed || epoch != _sessionEpoch) return;

    final wakeLabel = _formatWakePhrase(_settings.wakePhrase);
    state = state.copyWith(
      phase: VoiceAssistantPhase.passiveListening,
      soundLevel: 0.0,
      needsUserGesture: false,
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
      if (kIsWeb) {
        state = state.copyWith(
          phase: VoiceAssistantPhase.idle,
          needsUserGesture: true,
          statusMessage:
              'Click anywhere once to allow mic & start listening for "$wakeLabel"',
        );
      } else {
        _schedulePassiveRestart(epoch, delayMs: 900);
      }
    }
  }

  void _onPassiveResult(SpeechRecognitionResult result, int epoch) {
    if (_disposed || epoch != _sessionEpoch) return;
    if (state.phase != VoiceAssistantPhase.passiveListening) return;

    final words = result.recognizedWords.trim();
    if (words.isEmpty) return;
    _passiveClientErrorRetries = 0;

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
    await _safeCancelSpeech();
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
    await _safeCancelSpeech();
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
    _activeSilenceTimer = Timer(
      Duration(seconds: _activeCapturedText.isNotEmpty ? 4 : 10),
      () {
        if (_disposed || epoch != _sessionEpoch) return;
        if (state.phase == VoiceAssistantPhase.activeListening) {
          unawaited(finishActiveListeningNow());
        }
      },
    );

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
    _activeSilenceTimer = Timer(const Duration(milliseconds: 2200), () {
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
    await _safeCancelSpeech();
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
          final created = await _ref
              .read(remindersProvider.notifier)
              .createFromIntent(result: result, rawTranscript: transcript);
          // If the parsed due time is already within the past 2s (e.g. "now"),
          // mark it announced so it doesn't immediately double-speak right after
          // the confirmation sentence.
          if (created.reminderAt != null &&
              !created.reminderAt!.isAfter(DateTime.now())) {
            await _persistAnnouncedKey(_occurrenceKey(created));
          }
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

      await _speakSafely(spokenText);

      if (_disposed || epoch != _sessionEpoch) return;
      if (_pendingDueQueue.isNotEmpty) {
        await _drainDueNarrationQueue();
      } else {
        await _resumePostAction();
      }
    } on AIEngineException catch (e) {
      if (_disposed || epoch != _sessionEpoch) return;
      state = state.copyWith(
        phase: VoiceAssistantPhase.error,
        statusMessage: 'AI engine error',
        errorMessage: e.message,
      );
      await _speakSafely(e.message);
      if (_disposed || epoch != _sessionEpoch) return;
      if (_settings.alwaysOnWakeEnabled) {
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
    if (_settings.alwaysOnWakeEnabled && state.micPermissionGranted) {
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
    if (_disposed || _isCancellingSpeech) return;
    final currentEpoch = _sessionEpoch;
    if (status == 'done' ||
        status == 'notListening' ||
        status == 'doneNoResult') {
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
    if (_disposed || _isCancellingSpeech) return;
    final currentEpoch = _sessionEpoch;
    final msg = error.errorMsg.toLowerCase();
    debugPrint('STT error ($msg, permanent=${error.permanent})');

    if (msg.contains('not-allowed') ||
        msg.contains('service-not-allowed') ||
        msg.contains('audio-capture') ||
        msg.contains('not supported')) {
      _restartTimer?.cancel();
      final wakeLabel = _formatWakePhrase(_settings.wakePhrase);
      state = state.copyWith(
        phase: VoiceAssistantPhase.idle,
        needsUserGesture: kIsWeb,
        statusMessage: kIsWeb
            ? 'Click anywhere once & allow mic to listen for "$wakeLabel"'
            : 'Microphone unavailable ($msg)',
        errorMessage: kIsWeb
            ? 'Browser blocked automatic microphone start. Click anywhere on this page and allow microphone access for "$wakeLabel" hands-free mode.'
            : 'Speech recognizer error: ${error.errorMsg}',
      );
      return;
    }

    if (state.phase == VoiceAssistantPhase.passiveListening) {
      if (msg.contains('error_no_match') ||
          msg.contains('error_speech_timeout')) {
        _passiveClientErrorRetries = 0;
        _schedulePassiveRestart(currentEpoch, delayMs: 350);
        return;
      }

      if (msg.contains('error_client')) {
        _passiveClientErrorRetries++;
        if (_passiveClientErrorRetries >= _maxPassiveClientRetries) {
          _restartTimer?.cancel();
          state = state.copyWith(
            phase: VoiceAssistantPhase.error,
            soundLevel: 0.0,
            statusMessage: 'Speech service unavailable',
            errorMessage: error.errorMsg,
          );
          return;
        }

        final delayMs = 500 * (1 << (_passiveClientErrorRetries - 1));
        _schedulePassiveRestart(currentEpoch, delayMs: delayMs);
        return;
      }

      if (error.permanent) {
        _restartTimer?.cancel();
        state = state.copyWith(
          phase: VoiceAssistantPhase.error,
          soundLevel: 0.0,
          statusMessage: 'Speech recognition stopped',
          errorMessage: error.errorMsg,
        );
        return;
      }
      _schedulePassiveRestart(currentEpoch, delayMs: 1500);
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
    _dueExactTimer?.cancel();
    _duePollTimer?.cancel();
    _notificationTapSub?.cancel();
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
