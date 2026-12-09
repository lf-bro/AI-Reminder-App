import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../ai_engine/data/gemma_model_manager.dart';
import '../../../ai_engine/presentation/ai_engine_provider.dart';
import '../../../wake_word/presentation/voice_pipeline_controller.dart';
import '../../domain/app_settings.dart';
import '../widgets/ai_setup_dialog.dart';
import '../settings_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    return Scaffold(
      backgroundColor: AppTheme.obsidianBg,
      appBar: AppBar(title: const Text('Settings')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Could not load settings: $error'),
          ),
        ),
        data: (settings) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const _SectionLabel(title: 'AI ASSISTANT'),
            const SizedBox(height: 10),
            _GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        settings.engineMode == AIEngineMode.cloudGemini
                            ? Icons.cloud_outlined
                            : Icons.memory_rounded,
                        color: settings.engineMode == AIEngineMode.cloudGemini
                            ? AppTheme.electricCyan
                            : AppTheme.neuralViolet,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              settings.engineMode == AIEngineMode.cloudGemini
                                  ? 'Gemini'
                                  : 'On-device Gemma',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _assistantStatus(settings),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => showDialog<bool>(
                        context: context,
                        builder: (_) => AISetupDialog(
                          initialMode: settings.engineMode,
                        ),
                      ),
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('Choose AI assistant'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const _SectionLabel(title: 'VOICE'),
            const SizedBox(height: 10),
            _GlassCard(
              child: Material(
                color: Colors.transparent,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: settings.alwaysOnWakeEnabled,
                  activeThumbColor: AppTheme.electricCyan,
                  title: const Text('Hands-free listening'),
                  subtitle: const Text(
                    'Listen for your wake phrase while the app is open.',
                  ),
                  onChanged: (enabled) => ref
                      .read(settingsProvider.notifier)
                      .setAlwaysOnWake(enabled),
                ),
              ),
            ),
            const SizedBox(height: 22),
            _GlassCard(
              child: Material(
                color: Colors.transparent,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Additional settings'),
                  subtitle: const Text(
                    'Wake phrase, model options, voice tuning and diagnostics',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AdditionalSettingsScreen(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _assistantStatus(AppSettings settings) {
    return switch (settings.engineMode) {
      AIEngineMode.cloudGemini => settings.hasGeminiApiKey
          ? 'Ready · API key saved securely'
          : 'Needs a Gemini API key',
      AIEngineMode.onDeviceGemma => settings.gemmaModelPath != null
          ? 'Gemma model installed'
          : 'Gemma model needs to be downloaded',
    };
  }
}

class AdditionalSettingsScreen extends ConsumerStatefulWidget {
  const AdditionalSettingsScreen({super.key});

  @override
  ConsumerState<AdditionalSettingsScreen> createState() =>
      _AdditionalSettingsScreenState();
}

class _AdditionalSettingsScreenState
    extends ConsumerState<AdditionalSettingsScreen> {
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _wakePhraseController = TextEditingController();
  final TextEditingController _downloadUrlController = TextEditingController();

  bool _obscureApiKey = true;
  bool _isSavingKey = false;
  bool _isTestingGemma = false;
  ModelDownloadProgress? _downloadProgress;
  StreamSubscription<ModelDownloadProgress>? _downloadSub;

  @override
  void initState() {
    super.initState();
    _loadInitialFields();
  }

  Future<void> _loadInitialFields() async {
    final notifier = ref.read(settingsProvider.notifier);
    final key = await notifier.readGeminiApiKey();
    final settings = ref.read(settingsProvider).value ?? AppSettings.defaults();
    if (!mounted) return;
    setState(() {
      _apiKeyController.text = key ?? '';
      _wakePhraseController.text = settings.wakePhrase;
    });
  }

  @override
  void dispose() {
    unawaited(_downloadSub?.cancel());
    _apiKeyController.dispose();
    _wakePhraseController.dispose();
    _downloadUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings =
        ref.watch(settingsProvider).value ?? AppSettings.defaults();
    final notifier = ref.read(settingsProvider.notifier);

    return Scaffold(
      backgroundColor: AppTheme.obsidianBg,
      appBar: AppBar(title: const Text('Additional Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          const _SectionLabel(title: 'ACTIVE AI ENGINE'),
          const SizedBox(height: 10),
          _GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<AIEngineMode>(
                  segments: const [
                    ButtonSegment(
                      value: AIEngineMode.cloudGemini,
                      icon: Icon(Icons.cloud_outlined, size: 18),
                      label: Text('Cloud · Gemini'),
                    ),
                    ButtonSegment(
                      value: AIEngineMode.onDeviceGemma,
                      icon: Icon(Icons.memory_rounded, size: 18),
                      label: Text('On-Device · Gemma 4'),
                    ),
                  ],
                  selected: {settings.engineMode},
                  style: ButtonStyle(
                    backgroundColor: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.selected)) {
                        return settings.engineMode == AIEngineMode.cloudGemini
                            ? AppTheme.electricCyan.withValues(alpha: 0.22)
                            : AppTheme.neuralViolet.withValues(alpha: 0.25);
                      }
                      return Colors.transparent;
                    }),
                    foregroundColor: WidgetStateProperty.all(
                      AppTheme.textPrimary,
                    ),
                    side: WidgetStateProperty.all(
                      const BorderSide(color: AppTheme.glassBorder),
                    ),
                  ),
                  onSelectionChanged: (selected) {
                    notifier.setEngineMode(selected.first);
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  settings.engineMode == AIEngineMode.cloudGemini
                      ? 'Structured JSON Schema decoding via Google Gemini API. Fast, accurate temporal reasoning with zero local model storage.'
                      : '100% offline inference using quantized Gemma 4 E2B (.litertlm) via Google LiteRT-LM native runtime.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // Cloud Gemini Configuration
          const _SectionLabel(title: 'CLOUD · GEMINI API'),
          const SizedBox(height: 10),
          _GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.key_rounded,
                      size: 18,
                      color: AppTheme.electricCyan,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Gemini API Key (Encrypted Storage)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _apiKeyController,
                  obscureText: _obscureApiKey,
                  decoration: InputDecoration(
                    hintText: 'AIza...',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureApiKey
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureApiKey = !_obscureApiKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue:
                            AppConstants.availableGeminiModels.contains(
                              settings.geminiModel,
                            )
                            ? settings.geminiModel
                            : AppConstants.defaultGeminiModel,
                        dropdownColor: AppTheme.obsidianElevated,
                        decoration: const InputDecoration(
                          labelText: 'Gemini Model',
                        ),
                        items: AppConstants.availableGeminiModels
                            .map(
                              (model) => DropdownMenuItem(
                                value: model,
                                child: Text(model),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) notifier.setGeminiModel(value);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _isSavingKey
                          ? null
                          : () async {
                              setState(() => _isSavingKey = true);
                              await notifier.saveGeminiApiKey(
                                _apiKeyController.text,
                              );
                              if (!context.mounted) return;
                              setState(() => _isSavingKey = false);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Gemini API key saved securely.',
                                  ),
                                ),
                              );
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.electricCyan,
                        foregroundColor: AppTheme.obsidianBg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 16,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: _isSavingKey
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text(
                              'Save',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // On-Device Gemma 4 E2B Model Manager
          const _SectionLabel(title: 'ON-DEVICE · GEMMA 4 E2B (LITERT-LM)'),
          const SizedBox(height: 10),
          _buildGemmaManagerCard(context, settings, notifier),
          const SizedBox(height: 22),

          // Hands-Free Voice & TTS Controls
          const _SectionLabel(title: 'HANDS-FREE & VOICE CONTROLS'),
          const SizedBox(height: 10),
          _GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: settings.alwaysOnWakeEnabled,
                    activeThumbColor: AppTheme.electricCyan,
                    title: const Text('Always-On Wake Word Listener'),
                    subtitle: Text(
                      'Continuously listen for "${settings.wakePhrase}" hands-free.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    onChanged: (val) => notifier.setAlwaysOnWake(val),
                  ),
                ),
                const Divider(color: AppTheme.glassBorder),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: settings.foregroundServiceEnabled,
                    activeThumbColor: AppTheme.electricCyan,
                    title: const Text('Android Foreground Service + Wake Lock'),
                    subtitle: Text(
                      'Prevents OS Doze mode from suspending the mic listener.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    onChanged: (val) => notifier.setForegroundService(val),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Wake Phrase',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final preset in ['hey nova', 'hey reminder'])
                      ChoiceChip(
                        label: Text(preset),
                        selected: settings.wakePhrase == preset,
                        selectedColor: AppTheme.electricCyan.withValues(
                          alpha: 0.22,
                        ),
                        onSelected: (_) {
                          _wakePhraseController.text = preset;
                          notifier.setWakePhrase(preset);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _wakePhraseController,
                        decoration: const InputDecoration(
                          hintText: 'Custom wake phrase (e.g. hey nova)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: () {
                        notifier.setWakePhrase(_wakePhraseController.text);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Wake phrase updated to "${_wakePhraseController.text.trim().toLowerCase()}".',
                            ),
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 15,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Apply'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Wake Sensitivity',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    Text(
                      '${(settings.wakeSensitivity * 100).round()}%',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: AppTheme.electricCyan,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: settings.wakeSensitivity,
                  min: 0.2,
                  max: 1.0,
                  divisions: 8,
                  activeColor: AppTheme.electricCyan,
                  onChanged: (val) => notifier.setWakeSensitivity(val),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'TTS Speech Rate',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    Text(
                      '${settings.ttsSpeechRate.toStringAsFixed(2)}x',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: AppTheme.neuralViolet,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: settings.ttsSpeechRate,
                  min: 0.25,
                  max: 0.85,
                  divisions: 12,
                  activeColor: AppTheme.neuralViolet,
                  onChanged: (val) => notifier.setTtsSpeechRate(val),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        ref.read(voicePipelineProvider.notifier).testTtsVoice(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.electricCyan,
                      side: BorderSide(
                        color: AppTheme.electricCyan.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.volume_up_rounded),
                    label: const Text('Test TTS Confirmation Voice'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGemmaManagerCard(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final runtimeAsync = ref.watch(liteRtRuntimeStatusProvider);
    final memAsync = ref.watch(deviceMemoryInfoProvider);
    final modelAsync = ref.watch(storedGemmaModelProvider);

    return _GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          runtimeAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text('Runtime check failed: $e'),
            data: (status) => Row(
              children: [
                Icon(
                  status.nativeLibraryLinked
                      ? Icons.check_circle_rounded
                      : Icons.info_outline_rounded,
                  size: 18,
                  color: status.nativeLibraryLinked
                      ? AppTheme.emerald
                      : AppTheme.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status.detail ?? status.runtimeName,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: status.nativeLibraryLinked
                          ? AppTheme.emerald
                          : AppTheme.amber,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          memAsync.when(
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
            data: (mem) => Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.glassBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.sd_storage_outlined,
                    size: 18,
                    color: mem.meetsGemmaMinimum
                        ? AppTheme.electricCyan
                        : AppTheme.coral,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mem.platformSummary,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        Text(
                          mem.totalRamMb > 0
                              ? 'Total RAM: ${(mem.totalRamMb / 1024).toStringAsFixed(1)} GB · Available: ${(mem.availableRamMb / 1024).toStringAsFixed(1)} GB'
                              : 'RAM telemetry available on physical Android/iOS devices',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          modelAsync.when(
            loading: () => const SizedBox.shrink(),
            error: (e, _) => Text('Model inspection error: $e'),
            data: (info) => Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.glassBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    info.exists
                        ? Icons.smart_toy_rounded
                        : Icons.download_for_offline_outlined,
                    color: info.exists
                        ? AppTheme.neuralViolet
                        : AppTheme.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.exists
                              ? (info.fileName ?? 'Gemma 4 E2B Model')
                              : 'No .litertlm model imported',
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        Text(
                          info.exists
                              ? 'Size: ${info.formattedSize} · Ready in app storage'
                              : 'Import gemma-4-E2B-it.litertlm or download below',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  if (info.exists)
                    IconButton(
                      tooltip: 'Delete local model',
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: AppTheme.coral,
                      ),
                      onPressed: () async {
                        await ref.read(liteRtLmChannelProvider).unloadModel();
                        await ref
                            .read(gemmaModelManagerProvider)
                            .deleteModel(info.path);
                        await notifier.setGemmaModelPath(null);
                        ref.invalidate(storedGemmaModelProvider);
                        ref.invalidate(liteRtRuntimeStatusProvider);
                      },
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                'Accelerator Backend',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const Spacer(),
              SegmentedButton<LiteRtBackend>(
                segments: const [
                  ButtonSegment(value: LiteRtBackend.gpu, label: Text('GPU')),
                  ButtonSegment(value: LiteRtBackend.cpu, label: Text('CPU')),
                ],
                selected: {settings.liteRtBackend},
                onSelectionChanged: (s) => notifier.setLiteRtBackend(s.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _pickModelFile(context, notifier),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.neuralViolet,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('Import .litertlm'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isTestingGemma
                      ? null
                      : () => _testLoadModel(context, settings),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _isTestingGemma
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('Load Engine'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _downloadUrlController,
                  decoration: const InputDecoration(
                    hintText: 'Direct .litertlm URL (Hugging Face / CDN)',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Download model',
                onPressed: _downloadProgress != null
                    ? null
                    : () => _startModelDownload(notifier),
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.electricCyan,
                  foregroundColor: AppTheme.obsidianBg,
                ),
                icon: const Icon(Icons.download_rounded),
              ),
            ],
          ),
          if (_downloadProgress != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: _downloadProgress!.progress,
              color: AppTheme.electricCyan,
              backgroundColor: AppTheme.obsidianBg,
            ),
            const SizedBox(height: 4),
            Text(
              _downloadProgress!.progress != null
                  ? 'Downloading... ${(_downloadProgress!.progress! * 100).toStringAsFixed(1)}%'
                  : 'Downloaded ${(_downloadProgress!.bytesReceived / (1024 * 1024)).toStringAsFixed(1)} MB...',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickModelFile(
    BuildContext context,
    SettingsNotifier notifier,
  ) async {
    try {
      final info = await ref
          .read(gemmaModelManagerProvider)
          .pickAndImportModelFile();
      if (info == null) return;
      await notifier.setGemmaModelPath(info.path);
      ref.invalidate(storedGemmaModelProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported ${info.fileName} (${info.formattedSize}).'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _startModelDownload(SettingsNotifier notifier) async {
    final uri = Uri.tryParse(_downloadUrlController.text.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid HTTPS model URL.')),
      );
      return;
    }

    await _downloadSub?.cancel();
    if (!mounted) return;
    _downloadSub = ref
        .read(gemmaModelManagerProvider)
        .downloadModel(url: uri)
        .listen(
          (progress) async {
            if (!mounted) return;
            setState(() => _downloadProgress = progress);
            if (progress.isCompleted && progress.savedPath != null) {
              await notifier.setGemmaModelPath(progress.savedPath);
              ref.invalidate(storedGemmaModelProvider);
              if (!mounted) return;
              setState(() => _downloadProgress = null);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Gemma 4 E2B model downloaded successfully.'),
                ),
              );
            }
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() => _downloadProgress = null);
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Download failed: $error')));
          },
        );
  }

  Future<void> _testLoadModel(
    BuildContext context,
    AppSettings settings,
  ) async {
    setState(() => _isTestingGemma = true);
    try {
      final info = await ref
          .read(gemmaModelManagerProvider)
          .inspectModel(settings.gemmaModelPath);
      if (!info.exists || info.path == null) {
        throw StateError('Import or download a .litertlm model file first.');
      }
      await ref
          .read(liteRtLmChannelProvider)
          .initializeModel(
            modelPath: info.path!,
            backend: settings.liteRtBackend,
          );
      ref.invalidate(liteRtRuntimeStatusProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gemma 4 E2B loaded into LiteRT-LM successfully.'),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Load failed: $e')));
    } finally {
      if (mounted) setState(() => _isTestingGemma = false);
    }
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: AppTheme.electricCyan,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.glassFill,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: child,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: defaultTargetPlatform == TargetPlatform.android
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: card,
            ),
    );
  }
}
