import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wake_word/presentation/voice_pipeline_state.dart';
import '../../domain/ai_intent_result.dart';

/// Glassmorphic streaming transcript bubble + AI parsed intent badge.
class LiveTranscriptPill extends StatelessWidget {
  const LiveTranscriptPill({
    super.key,
    required this.pipelineState,
    required this.wakePhrase,
  });

  final VoicePipelineState pipelineState;
  final String wakePhrase;

  @override
  Widget build(BuildContext context) {
    final hasTranscript = pipelineState.liveTranscript.trim().isNotEmpty;
    final intentResult = pipelineState.lastIntentResult;
    final hasError =
        pipelineState.errorMessage != null &&
        pipelineState.errorMessage!.isNotEmpty;

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: AppTheme.glassFill,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: hasError
                  ? AppTheme.coral.withValues(alpha: 0.45)
                  : AppTheme.glassBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _PhaseBadge(phase: pipelineState.phase),
                  const Spacer(),
                  if (intentResult != null)
                    _IntentBadge(intent: intentResult.intent),
                ],
              ),
              const SizedBox(height: 8),
              if (hasError)
                Text(
                  pipelineState.errorMessage!,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: AppTheme.coral),
                )
              else if (hasTranscript)
                Text(
                  '"${pipelineState.liveTranscript}"',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                )
              else
                Text(
                  'Say "$wakePhrase" followed by a note or reminder — e.g. "Remind me to send the mockup tomorrow at 10:30 AM."',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppTheme.textSecondary,
                  ),
                ),
              if (intentResult != null && !hasError) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.electricCyan.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppTheme.electricCyan.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        size: 16,
                        color: AppTheme.electricCyan,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          intentResult.spokenConfirmation,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: AppTheme.textPrimary,
                                fontSize: 13,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PhaseBadge extends StatelessWidget {
  const _PhaseBadge({required this.phase});

  final VoiceAssistantPhase phase;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (phase) {
      VoiceAssistantPhase.idle => ('STANDBY', AppTheme.textMuted),
      VoiceAssistantPhase.passiveListening => (
        'WAKE LISTENER',
        AppTheme.electricCyan,
      ),
      VoiceAssistantPhase.wakeTriggered => ('WAKE TRIGGERED', Colors.white),
      VoiceAssistantPhase.activeListening => ('LISTENING', AppTheme.emerald),
      VoiceAssistantPhase.thinking => ('PARSING INTENT', AppTheme.neuralViolet),
      VoiceAssistantPhase.speaking => ('SPEAKING', AppTheme.emerald),
      VoiceAssistantPhase.error => ('ATTENTION', AppTheme.coral),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 6),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
      ],
    );
  }
}

class _IntentBadge extends StatelessWidget {
  const _IntentBadge({required this.intent});

  final AIIntentType intent;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (intent) {
      AIIntentType.createNoteWithReminder => (
        'REMINDER SAVED',
        AppTheme.electricCyan,
      ),
      AIIntentType.createNoteOnly => ('NOTE SAVED', AppTheme.neuralViolet),
      AIIntentType.queryReminders => ('SCHEDULE QUERY', AppTheme.emerald),
      AIIntentType.unknown => ('CLARIFY', AppTheme.amber),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
