import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../settings/domain/app_settings.dart';
import '../../../settings/presentation/screens/settings_screen.dart';
import '../../../settings/presentation/settings_provider.dart';
import '../../../wake_word/presentation/voice_pipeline_controller.dart';
import '../../../wake_word/presentation/voice_pipeline_state.dart';
import '../../domain/reminder_item.dart';
import '../reminders_provider.dart';
import '../widgets/live_transcript_pill.dart';
import '../widgets/reminder_card.dart';
import '../widgets/voice_orb.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _showCompleted = false;

  @override
  Widget build(BuildContext context) {
    final settings =
        ref.watch(settingsProvider).value ?? AppSettings.defaults();
    final pipelineState = ref.watch(voicePipelineProvider);
    final pipelineCtrl = ref.read(voicePipelineProvider.notifier);
    final remindersAsync = ref.watch(remindersProvider);

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (pipelineState.needsUserGesture) {
          pipelineCtrl.onBrowserUserGesture();
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            // Ambient Midnight Obsidian background gradients
            const _AmbientBackground(),
            SafeArea(
              child: CustomScrollView(
                physics: const BouncingScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Column(
                        children: [
                          _TopHeader(
                            settings: settings,
                            pipelineState: pipelineState,
                            onOpenSettings: () => _openSettings(context),
                            onToggleHandsFree: () async {
                              if (settings.alwaysOnWakeEnabled &&
                                  pipelineState.phase ==
                                      VoiceAssistantPhase.idle) {
                                await pipelineCtrl.startHandsFreeMode();
                                return;
                              }
                              final next = !settings.alwaysOnWakeEnabled;
                              await ref
                                  .read(settingsProvider.notifier)
                                  .setAlwaysOnWake(next);
                            },
                          ),
                          const SizedBox(height: 12),
                          VoiceOrb(
                            phase: pipelineState.phase,
                            soundLevel: pipelineState.soundLevel,
                            onTap: () => pipelineCtrl.onVoiceOrbTapped(),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            pipelineState.statusMessage,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color:
                                      pipelineState.phase ==
                                          VoiceAssistantPhase.error
                                      ? AppTheme.coral
                                      : AppTheme.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                          if (pipelineState.micPermissionNeedsSettings)
                            TextButton.icon(
                              onPressed: pipelineCtrl.openMicrophoneSettings,
                              icon: const Icon(Icons.settings_rounded),
                              label: const Text('Open app settings'),
                            ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _ActionPillButton(
                                icon: Icons.mic_rounded,
                                label:
                                    pipelineState.phase ==
                                        VoiceAssistantPhase.activeListening
                                    ? 'Finish'
                                    : 'Speak Now',
                                accent: AppTheme.electricCyan,
                                onTap: () => pipelineCtrl.onVoiceOrbTapped(),
                              ),
                              const SizedBox(width: 10),
                              _ActionPillButton(
                                icon: Icons.keyboard_alt_outlined,
                                label: 'Type Command',
                                accent: AppTheme.neuralViolet,
                                onTap: () => _showTypeCommandSheet(context),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (pipelineState.activeDueReminder != null) ...[
                            _DueReminderAlertBanner(
                              item: pipelineState.activeDueReminder!,
                              onComplete: () {
                                final due = pipelineState.activeDueReminder!;
                                ref
                                    .read(remindersProvider.notifier)
                                    .toggleCompleted(due);
                              },
                            ),
                            const SizedBox(height: 12),
                          ],
                          LiveTranscriptPill(
                            pipelineState: pipelineState,
                            wakePhrase: _titleCase(settings.wakePhrase),
                          ),
                          const SizedBox(height: 22),
                        ],
                      ),
                    ),
                  ),
                  ...remindersAsync.when(
                    loading: () => [
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ),
                    ],
                    error: (err, _) => [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            'Failed to load reminders: $err',
                            style: const TextStyle(color: AppTheme.coral),
                          ),
                        ),
                      ),
                    ],
                    data: (items) => _buildReminderSections(context, items),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 36)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildReminderSections(
    BuildContext context,
    List<ReminderItem> items,
  ) {
    if (items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _EmptyFeedCard(
              onTrySample: () => ref
                  .read(voicePipelineProvider.notifier)
                  .submitTextCommand(
                    'Take a note that the client wants the logo in navy blue, and remind me to send the updated mockup tomorrow at 10:30 AM.',
                  ),
            ),
          ),
        ),
      ];
    }

    final now = DateTime.now();
    final active = items.where((i) => !i.isCompleted).toList();
    final completed = items.where((i) => i.isCompleted).toList();

    final todayItems = active
        .where((i) => i.isDueToday(now) || i.isOverdue)
        .toList();
    final upcomingItems = active
        .where((i) => i.isUpcomingAfterToday(now))
        .toList();
    final noteItems = active.where((i) => i.isNoteOnly).toList();

    final slivers = <Widget>[];

    void addSection(
      String title,
      IconData icon,
      Color color,
      List<ReminderItem> list,
    ) {
      if (list.isEmpty) return;
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Row(
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${list.length}',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: color,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.separated(
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = list[index];
              return ReminderCard(
                item: item,
                onToggleComplete: () =>
                    ref.read(remindersProvider.notifier).toggleCompleted(item),
                onDelete: () => _deleteWithUndo(context, item),
                onSpeak: () => ref
                    .read(voicePipelineProvider.notifier)
                    .narrateReminderNow(item),
              );
            },
          ),
        ),
      );
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 18)));
    }

    addSection('Today', Icons.today_rounded, AppTheme.electricCyan, todayItems);
    addSection(
      'Upcoming',
      Icons.event_note_rounded,
      AppTheme.neuralViolet,
      upcomingItems,
    );
    addSection(
      'Notes',
      Icons.sticky_note_2_outlined,
      AppTheme.amber,
      noteItems,
    );

    if (completed.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: InkWell(
              onTap: () => setState(() => _showCompleted = !_showCompleted),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      _showCompleted
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Completed (${completed.length})',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      if (_showCompleted) {
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.separated(
              itemCount: completed.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = completed[index];
                return ReminderCard(
                  item: item,
                  onToggleComplete: () => ref
                      .read(remindersProvider.notifier)
                      .toggleCompleted(item),
                  onDelete: () => _deleteWithUndo(context, item),
                );
              },
            ),
          ),
        );
      }
    }

    return slivers;
  }

  void _deleteWithUndo(BuildContext context, ReminderItem item) {
    final notifier = ref.read(remindersProvider.notifier);
    notifier.deleteItem(item);

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted "${item.title}"'),
          action: SnackBarAction(
            label: 'UNDO',
            textColor: AppTheme.electricCyan,
            onPressed: () => notifier.restoreItem(item),
          ),
        ),
      );
  }

  void _openSettings(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  }

  Future<void> _showTypeCommandSheet(BuildContext context) async {
    final controller = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.obsidianSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(sheetCtx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Send Natural Command',
                style: Theme.of(sheetCtx).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Type anything you would say aloud — Nova will parse the intent, schedule the alarm, and speak back.',
                style: Theme.of(sheetCtx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 3,
                minLines: 1,
                textInputAction: TextInputAction.send,
                decoration: const InputDecoration(
                  hintText: 'e.g. Remind me to buy milk tomorrow at 9 AM...',
                ),
                onSubmitted: (value) {
                  if (value.trim().isEmpty) return;
                  Navigator.of(sheetCtx).pop();
                  ref
                      .read(voicePipelineProvider.notifier)
                      .submitTextCommand(value);
                },
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    final text = controller.text.trim();
                    if (text.isEmpty) return;
                    Navigator.of(sheetCtx).pop();
                    ref
                        .read(voicePipelineProvider.notifier)
                        .submitTextCommand(text);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.electricCyan,
                    foregroundColor: AppTheme.obsidianBg,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text(
                    'Run AI Intent Engine',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    controller.dispose();
  }

  String _titleCase(String phrase) {
    return phrase
        .split(' ')
        .where((p) => p.isNotEmpty)
        .map((p) => '${p[0].toUpperCase()}${p.substring(1)}')
        .join(' ');
  }
}

class _AmbientBackground extends StatelessWidget {
  const _AmbientBackground();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: DecoratedBox(
        decoration: const BoxDecoration(color: AppTheme.obsidianBg),
        child: Stack(
          children: [
            Positioned(
              top: -110,
              left: -80,
              child: Container(
                width: 300,
                height: 300,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppTheme.electricCyan.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 60,
              right: -90,
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppTheme.neuralViolet.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopHeader extends StatelessWidget {
  const _TopHeader({
    required this.settings,
    required this.pipelineState,
    required this.onOpenSettings,
    required this.onToggleHandsFree,
  });

  final AppSettings settings;
  final VoicePipelineState pipelineState;
  final VoidCallback onOpenSettings;
  final VoidCallback onToggleHandsFree;

  @override
  Widget build(BuildContext context) {
    final isCloud = settings.engineMode == AIEngineMode.cloudGemini;
    final engineColor = isCloud ? AppTheme.electricCyan : AppTheme.neuralViolet;

    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(
              colors: [AppTheme.electricCyan, AppTheme.neuralViolet],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: const Icon(
            Icons.auto_awesome_rounded,
            color: AppTheme.obsidianBg,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppConstants.appName,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 16.5,
                ),
              ),
              GestureDetector(
                onTap: onOpenSettings,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: engineColor,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        pipelineState.activeEngineLabel,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: engineColor, fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: settings.alwaysOnWakeEnabled
              ? 'Pause hands-free wake word'
              : 'Enable hands-free wake word',
          onPressed: onToggleHandsFree,
          style: IconButton.styleFrom(
            backgroundColor: settings.alwaysOnWakeEnabled
                ? AppTheme.electricCyan.withValues(alpha: 0.14)
                : AppTheme.glassFill,
            side: BorderSide(
              color: settings.alwaysOnWakeEnabled
                  ? AppTheme.electricCyan.withValues(alpha: 0.4)
                  : AppTheme.glassBorder,
            ),
          ),
          icon: Icon(
            settings.alwaysOnWakeEnabled
                ? Icons.hearing_rounded
                : Icons.hearing_disabled_rounded,
            size: 20,
            color: settings.alwaysOnWakeEnabled
                ? AppTheme.electricCyan
                : AppTheme.textSecondary,
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'AI Engine & Voice Settings',
          onPressed: onOpenSettings,
          style: IconButton.styleFrom(
            backgroundColor: AppTheme.glassFill,
            side: const BorderSide(color: AppTheme.glassBorder),
          ),
          icon: const Icon(Icons.tune_rounded, size: 20),
        ),
      ],
    );
  }
}

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: accent),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DueReminderAlertBanner extends StatelessWidget {
  const _DueReminderAlertBanner({required this.item, required this.onComplete});

  final ReminderItem item;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.emerald.withValues(alpha: 0.20),
            AppTheme.electricCyan.withValues(alpha: 0.14),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.notifications_active_rounded,
            color: AppTheme.emerald,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'REMINDER DUE · SPEAKING',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: AppTheme.emerald,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onComplete,
            child: const Text(
              'Done',
              style: TextStyle(
                color: AppTheme.electricCyan,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyFeedCard extends StatelessWidget {
  const _EmptyFeedCard({required this.onTrySample});

  final VoidCallback onTrySample;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppTheme.glassFill,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.tips_and_updates_outlined,
                    color: AppTheme.electricCyan,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'No reminders or notes yet',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Speak naturally after the wake phrase, or test the AI intent parser with a sample prompt.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onTrySample,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.electricCyan,
                  side: BorderSide(
                    color: AppTheme.electricCyan.withValues(alpha: 0.45),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Test Sample Voice Command'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
