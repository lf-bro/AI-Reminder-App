import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../ai_engine/data/gemma_model_manager.dart';
import '../../domain/app_settings.dart';
import '../settings_provider.dart';
import '../../../ai_engine/presentation/ai_engine_provider.dart';

class AISetupDialog extends ConsumerStatefulWidget {
  const AISetupDialog({super.key, this.initialMode, this.allowDismiss = true});

  final AIEngineMode? initialMode;
  final bool allowDismiss;

  @override
  ConsumerState<AISetupDialog> createState() => _AISetupDialogState();
}

class _AISetupDialogState extends ConsumerState<AISetupDialog> {
  late final TextEditingController _apiKeyController;
  AIEngineMode? _selectedMode;
  StoredGemmaModelInfo? _storedModel;
  ModelDownloadProgress? _downloadProgress;
  StreamSubscription<ModelDownloadProgress>? _downloadSubscription;
  bool _isLoading = true;
  bool _isWorking = false;
  bool _obscureApiKey = true;
  String? _errorMessage;

  bool get _isDownloading => _downloadSubscription != null;
  bool get _supportsOnDeviceGemma =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _selectedMode = widget.initialMode;
    _apiKeyController = TextEditingController();
    unawaited(_loadExistingConfiguration());
  }

  @override
  void dispose() {
    unawaited(_downloadSubscription?.cancel());
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadExistingConfiguration() async {
    try {
      final settings =
          ref.read(settingsProvider).value ?? AppSettings.defaults();
      final apiKeyFuture = ref
          .read(settingsProvider.notifier)
          .readGeminiApiKey();
      final modelFuture = ref
          .read(gemmaModelManagerProvider)
          .inspectModel(settings.gemmaModelPath);
      final apiKey = await apiKeyFuture;
      final model = await modelFuture;
      if (!mounted) return;
      setState(() {
        _apiKeyController.text = apiKey ?? '';
        _storedModel = model;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Could not load saved AI settings: $error';
      });
    }
  }

  Future<void> _useGemini() async {
    final apiKey = _apiKeyController.text.trim();
    if (apiKey.isEmpty) {
      setState(() => _errorMessage = 'Enter your Gemini API key to continue.');
      return;
    }

    setState(() {
      _isWorking = true;
      _errorMessage = null;
    });
    try {
      final notifier = ref.read(settingsProvider.notifier);
      await notifier.saveGeminiApiKey(apiKey);
      await notifier.setEngineMode(AIEngineMode.cloudGemini);
      await notifier.completeAiSetup();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        _errorMessage = 'Could not save your Gemini setup: $error';
      });
    }
  }

  Future<void> _useGemma(String modelPath) async {
    setState(() {
      _isWorking = true;
      _errorMessage = null;
    });
    try {
      final notifier = ref.read(settingsProvider.notifier);
      await notifier.setGemmaModelPath(modelPath);
      await notifier.setEngineMode(AIEngineMode.onDeviceGemma);
      await notifier.completeAiSetup();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        _errorMessage = 'Could not finish Gemma setup: $error';
      });
    }
  }

  void _startGemmaDownload() {
    if (_isWorking || !_supportsOnDeviceGemma) return;
    setState(() {
      _isWorking = true;
      _downloadProgress = null;
      _errorMessage = null;
    });
    _downloadSubscription = ref
        .read(gemmaModelManagerProvider)
        .downloadModel(
          url: Uri.parse(AppConstants.defaultGemmaModelDownloadUrl),
        )
        .listen(
          (progress) {
            if (!mounted) return;
            setState(() => _downloadProgress = progress);
            final path = progress.savedPath;
            if (progress.isCompleted && path != null) {
              unawaited(_useGemma(path));
            }
          },
          onError: (Object error, StackTrace _) {
            if (!mounted) return;
            setState(() {
              _isWorking = false;
              _downloadSubscription = null;
              _errorMessage = 'Gemma download failed: $error';
            });
          },
          onDone: () {
            if (!mounted) return;
            setState(() {
              _downloadSubscription = null;
              if (_downloadProgress?.isCompleted != true) {
                _isWorking = false;
              }
            });
          },
        );
  }

  Future<void> _cancelDownload() async {
    await _downloadSubscription?.cancel();
    if (!mounted) return;
    setState(() {
      _downloadSubscription = null;
      _downloadProgress = null;
      _isWorking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings =
        ref.watch(settingsProvider).value ?? AppSettings.defaults();

    return PopScope(
      canPop: widget.allowDismiss,
      child: Dialog(
        backgroundColor: AppTheme.obsidianSurface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 660),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      color: AppTheme.electricCyan,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Choose your AI assistant',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (widget.allowDismiss)
                      IconButton(
                        tooltip: 'Close',
                        onPressed: _isWorking
                            ? null
                            : () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Choose how Nova understands your reminders. You can change this later in Settings.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 20),
                if (_selectedMode == null) ...[
                  _AssistantChoiceCard(
                    icon: Icons.cloud_outlined,
                    title: 'Gemini',
                    subtitle: 'Fast cloud AI · Requires a Google API key',
                    color: AppTheme.electricCyan,
                    onTap: _isLoading
                        ? null
                        : () => setState(() {
                            _selectedMode = AIEngineMode.cloudGemini;
                            _errorMessage = null;
                          }),
                  ),
                  const SizedBox(height: 10),
                  _AssistantChoiceCard(
                    icon: Icons.memory_rounded,
                    title: 'On-device Gemma',
                    subtitle:
                        'Private and offline · One-time ${AppConstants.defaultGemmaModelDownloadSize} download',
                    color: AppTheme.neuralViolet,
                    onTap: _isLoading || !_supportsOnDeviceGemma
                        ? null
                        : () => setState(() {
                            _selectedMode = AIEngineMode.onDeviceGemma;
                            _errorMessage = null;
                          }),
                  ),
                  if (!_supportsOnDeviceGemma) ...[
                    const SizedBox(height: 8),
                    Text(
                      'On-device Gemma is available in the Android and iOS apps.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ] else ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _isWorking
                          ? null
                          : () => setState(() {
                              _selectedMode = null;
                              _errorMessage = null;
                            }),
                      icon: const Icon(Icons.arrow_back_rounded),
                      label: const Text('Choose another'),
                    ),
                  ),
                  if (_selectedMode == AIEngineMode.cloudGemini)
                    _buildGeminiSetup(theme, settings)
                  else
                    _buildGemmaSetup(theme),
                ],
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppTheme.coral,
                    ),
                  ),
                ],
                if (widget.allowDismiss) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _isWorking
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGeminiSetup(ThemeData theme, AppSettings settings) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Gemini uses the internet to understand requests. Your API key is stored securely on this device.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _apiKeyController,
          enabled: !_isLoading && !_isWorking,
          obscureText: _obscureApiKey,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(
            labelText: 'Gemini API key',
            hintText: 'Paste your API key',
            suffixIcon: IconButton(
              tooltip: _obscureApiKey ? 'Show key' : 'Hide key',
              onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
              icon: Icon(
                _obscureApiKey
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (settings.hasGeminiApiKey)
          Text(
            'A saved key is already available. Leave it unchanged to keep using it.',
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _isLoading || _isWorking ? null : _useGemini,
          child: _isWorking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save and continue with Gemini'),
        ),
      ],
    );
  }

  Widget _buildGemmaSetup(ThemeData theme) {
    final model = _storedModel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Download Gemma once to use Nova offline. The download is about ${AppConstants.defaultGemmaModelDownloadSize}; Wi-Fi is recommended.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'Gemma works best on devices with at least 4 GB of RAM.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        if (_isLoading)
          const Center(child: CircularProgressIndicator())
        else if (model?.exists == true && model?.path != null)
          FilledButton.icon(
            onPressed: _isWorking ? null : () => _useGemma(model!.path!),
            icon: const Icon(Icons.check_circle_outline_rounded),
            label: Text('Use installed ${model!.fileName ?? 'Gemma model'}'),
          )
        else
          FilledButton.icon(
            onPressed: _isWorking ? null : _startGemmaDownload,
            icon: const Icon(Icons.download_rounded),
            label: const Text('Download Gemma 4'),
          ),
        if (_isDownloading) ...[
          const SizedBox(height: 14),
          LinearProgressIndicator(value: _downloadProgress?.progress),
          const SizedBox(height: 6),
          Text(
            _downloadProgress?.progress == null
                ? 'Downloading model…'
                : 'Downloading ${(_downloadProgress!.progress! * 100).toStringAsFixed(0)}%',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          TextButton(
            onPressed: _cancelDownload,
            child: const Text('Cancel download'),
          ),
        ],
      ],
    );
  }
}

class _AssistantChoiceCard extends StatelessWidget {
  const _AssistantChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: AppTheme.glassFill,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: color, size: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
