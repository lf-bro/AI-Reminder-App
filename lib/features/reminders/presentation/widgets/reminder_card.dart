import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/ai_intent_result.dart';
import '../../domain/reminder_item.dart';

/// Swipeable glassmorphic card for a scheduled reminder or voice note.
class ReminderCard extends StatelessWidget {
  const ReminderCard({
    super.key,
    required this.item,
    required this.onToggleComplete,
    required this.onDelete,
    this.onSpeak,
  });

  final ReminderItem item;
  final VoidCallback onToggleComplete;
  final VoidCallback onDelete;
  final VoidCallback? onSpeak;

  @override
  Widget build(BuildContext context) {
    final priorityColor = switch (item.priority) {
      ReminderPriority.high => AppTheme.coral,
      ReminderPriority.medium => AppTheme.amber,
      ReminderPriority.low => AppTheme.electricCyan,
    };

    return Dismissible(
      key: ValueKey(item.id),
      background: _SwipeActionBackground(
        alignment: Alignment.centerLeft,
        color: AppTheme.emerald,
        icon: item.isCompleted
            ? Icons.replay_rounded
            : Icons.check_circle_outline_rounded,
        label: item.isCompleted ? 'Restore' : 'Complete',
      ),
      secondaryBackground: const _SwipeActionBackground(
        alignment: Alignment.centerRight,
        color: AppTheme.coral,
        icon: Icons.delete_outline_rounded,
        label: 'Delete',
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          onToggleComplete();
          return false;
        }
        return true;
      },
      onDismissed: (_) => onDelete(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: InkWell(
            onTap: onToggleComplete,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: item.isCompleted
                    ? AppTheme.obsidianSurface.withValues(alpha: 0.45)
                    : AppTheme.glassFill,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: item.isOverdue
                      ? AppTheme.coral.withValues(alpha: 0.45)
                      : AppTheme.glassBorder,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      item.isCompleted
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: item.isCompleted
                          ? AppTheme.emerald
                          : priorityColor,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      decoration: item.isCompleted
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: item.isCompleted
                                          ? AppTheme.textMuted
                                          : AppTheme.textPrimary,
                                    ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (onSpeak != null)
                              IconButton(
                                tooltip: 'Narrate reminder',
                                onPressed: onSpeak,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                icon: const Icon(
                                  Icons.volume_up_rounded,
                                  size: 18,
                                  color: AppTheme.electricCyan,
                                ),
                              ),
                            const SizedBox(width: 4),
                            _PriorityPill(
                              priority: item.priority,
                              color: priorityColor,
                            ),
                          ],
                        ),
                        if (item.noteBody.isNotEmpty &&
                            item.noteBody.toLowerCase() !=
                                item.title.toLowerCase()) ...[
                          const SizedBox(height: 6),
                          Text(
                            item.noteBody,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: item.isCompleted
                                      ? AppTheme.textMuted
                                      : AppTheme.textSecondary,
                                ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (item.reminderAt != null)
                              _MetaChip(
                                icon: Icons.alarm_rounded,
                                label: _formatTimestamp(item.reminderAt!),
                                color: item.isOverdue
                                    ? AppTheme.coral
                                    : AppTheme.electricCyan,
                              ),
                            if (item.recurrence != RecurrenceRule.none)
                              _MetaChip(
                                icon: Icons.repeat_rounded,
                                label: item.recurrence.displayLabel,
                                color: AppTheme.neuralViolet,
                              ),
                            for (final tag in item.tags.take(3))
                              _TagChip(label: tag),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatTimestamp(DateTime dt) {
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final tomorrow = now.add(const Duration(days: 1));
    final isTomorrow =
        dt.year == tomorrow.year &&
        dt.month == tomorrow.month &&
        dt.day == tomorrow.day;

    final timePart = DateFormat('h:mm a').format(dt);
    if (isToday) return 'Today · $timePart';
    if (isTomorrow) return 'Tomorrow · $timePart';
    return DateFormat('MMM d · h:mm a').format(dt);
  }
}

class _PriorityPill extends StatelessWidget {
  const _PriorityPill({required this.priority, required this.color});

  final ReminderPriority priority;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        priority.wireValue,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: color, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Text(
        '#$label',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: AppTheme.textSecondary,
          fontSize: 11,
        ),
      ),
    );
  }
}

class _SwipeActionBackground extends StatelessWidget {
  const _SwipeActionBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
