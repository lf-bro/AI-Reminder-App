import '../../reminders/domain/ai_intent_result.dart';
import '../../reminders/domain/reminder_item.dart';

/// Finite state machine phases for the hands-free voice pipeline.
enum VoiceAssistantPhase {
  idle,
  passiveListening,
  wakeTriggered,
  activeListening,
  thinking,
  speaking,
  error,
}

class VoicePipelineState {
  const VoicePipelineState({
    required this.phase,
    required this.liveTranscript,
    required this.soundLevel,
    required this.statusMessage,
    required this.micPermissionGranted,
    required this.foregroundServiceRunning,
    required this.activeEngineLabel,
    this.needsUserGesture = false,
    this.micPermissionNeedsSettings = false,
    this.activeDueReminder,
    this.lastIntentResult,
    this.errorMessage,
  });

  factory VoicePipelineState.initial() => const VoicePipelineState(
        phase: VoiceAssistantPhase.idle,
        liveTranscript: '',
        soundLevel: 0.0,
        statusMessage: 'Starting hands-free wake listener...',
        micPermissionGranted: false,
        foregroundServiceRunning: false,
        activeEngineLabel: 'Gemini',
      );

  final VoiceAssistantPhase phase;
  final String liveTranscript;
  final double soundLevel;
  final String statusMessage;
  final bool micPermissionGranted;
  final bool foregroundServiceRunning;
  final String activeEngineLabel;
  final bool needsUserGesture;
  final bool micPermissionNeedsSettings;
  final ReminderItem? activeDueReminder;
  final AIIntentResult? lastIntentResult;
  final String? errorMessage;

  bool get isListening =>
      phase == VoiceAssistantPhase.passiveListening ||
      phase == VoiceAssistantPhase.activeListening;

  bool get isBusy =>
      phase == VoiceAssistantPhase.wakeTriggered ||
      phase == VoiceAssistantPhase.thinking ||
      phase == VoiceAssistantPhase.speaking;

  VoicePipelineState copyWith({
    VoiceAssistantPhase? phase,
    String? liveTranscript,
    double? soundLevel,
    String? statusMessage,
    bool? micPermissionGranted,
    bool? foregroundServiceRunning,
    String? activeEngineLabel,
    bool? needsUserGesture,
    bool? micPermissionNeedsSettings,
    ReminderItem? activeDueReminder,
    bool clearActiveDueReminder = false,
    AIIntentResult? lastIntentResult,
    bool clearLastIntentResult = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return VoicePipelineState(
      phase: phase ?? this.phase,
      liveTranscript: liveTranscript ?? this.liveTranscript,
      soundLevel: soundLevel ?? this.soundLevel,
      statusMessage: statusMessage ?? this.statusMessage,
      micPermissionGranted: micPermissionGranted ?? this.micPermissionGranted,
      foregroundServiceRunning:
          foregroundServiceRunning ?? this.foregroundServiceRunning,
      activeEngineLabel: activeEngineLabel ?? this.activeEngineLabel,
      needsUserGesture: needsUserGesture ?? this.needsUserGesture,
      micPermissionNeedsSettings:
          micPermissionNeedsSettings ?? this.micPermissionNeedsSettings,
      activeDueReminder: clearActiveDueReminder
          ? null
          : (activeDueReminder ?? this.activeDueReminder),
      lastIntentResult: clearLastIntentResult
          ? null
          : (lastIntentResult ?? this.lastIntentResult),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
