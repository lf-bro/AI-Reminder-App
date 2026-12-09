import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../wake_word/presentation/voice_pipeline_state.dart';

/// Audio-reactive hero visualizer orb that morphs smoothly across every
/// [VoiceAssistantPhase] state.
class VoiceOrb extends StatefulWidget {
  const VoiceOrb({
    super.key,
    required this.phase,
    required this.soundLevel,
    required this.onTap,
    this.size = 168,
  });

  final VoiceAssistantPhase phase;
  final double soundLevel;
  final VoidCallback onTap;
  final double size;

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb> with TickerProviderStateMixin {
  late final AnimationController _ambientController;
  late final AnimationController _burstController;
  double _smoothedSound = 0.0;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    if (_shouldAnimate(widget.phase)) {
      _ambientController.repeat();
    }

    _burstController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void didUpdateWidget(covariant VoiceOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _smoothedSound = (_smoothedSound * 0.65) + (widget.soundLevel * 0.35);
    if (_shouldAnimate(widget.phase)) {
      if (!_ambientController.isAnimating) {
        _ambientController.repeat();
      }
    } else {
      _ambientController.stop();
    }
    if (widget.phase == VoiceAssistantPhase.wakeTriggered &&
        oldWidget.phase != VoiceAssistantPhase.wakeTriggered) {
      _burstController.forward(from: 0.0);
    }
  }

  bool _shouldAnimate(VoiceAssistantPhase phase) =>
      phase != VoiceAssistantPhase.idle &&
      phase != VoiceAssistantPhase.passiveListening &&
      phase != VoiceAssistantPhase.error;

  @override
  void dispose() {
    _ambientController.dispose();
    _burstController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (primaryColor, secondaryColor, icon) = switch (widget.phase) {
      VoiceAssistantPhase.idle => (
        AppTheme.textMuted,
        AppTheme.neuralViolet.withValues(alpha: 0.4),
        Icons.mic_none_rounded,
      ),
      VoiceAssistantPhase.passiveListening => (
        AppTheme.electricCyan,
        AppTheme.neuralViolet,
        Icons.hearing_rounded,
      ),
      VoiceAssistantPhase.wakeTriggered => (
        AppTheme.electricCyan,
        Colors.white,
        Icons.bolt_rounded,
      ),
      VoiceAssistantPhase.activeListening => (
        AppTheme.electricCyan,
        AppTheme.emerald,
        Icons.graphic_eq_rounded,
      ),
      VoiceAssistantPhase.thinking => (
        AppTheme.neuralViolet,
        AppTheme.electricCyan,
        Icons.auto_awesome_rounded,
      ),
      VoiceAssistantPhase.speaking => (
        AppTheme.emerald,
        AppTheme.electricCyan,
        Icons.volume_up_rounded,
      ),
      VoiceAssistantPhase.error => (
        AppTheme.coral,
        AppTheme.amber,
        Icons.mic_off_rounded,
      ),
    };

    return Semantics(
      button: true,
      label: 'Voice Assistant Orb (${widget.phase.name})',
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: widget.size + 44,
          height: widget.size + 44,
          child: AnimatedBuilder(
            animation: Listenable.merge([_ambientController, _burstController]),
            builder: (context, child) {
              return CustomPaint(
                painter: _VoiceOrbPainter(
                  phase: widget.phase,
                  ambientProgress: _ambientController.value,
                  burstProgress: _burstController.value,
                  soundLevel: _smoothedSound,
                  primaryColor: primaryColor,
                  secondaryColor: secondaryColor,
                ),
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 280),
                    width: widget.size * 0.44,
                    height: widget.size * 0.44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.obsidianBg.withValues(alpha: 0.55),
                      border: Border.all(
                        color: primaryColor.withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: primaryColor.withValues(alpha: 0.25),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Icon(
                      icon,
                      size: widget.size * 0.20,
                      color: primaryColor,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _VoiceOrbPainter extends CustomPainter {
  _VoiceOrbPainter({
    required this.phase,
    required this.ambientProgress,
    required this.burstProgress,
    required this.soundLevel,
    required this.primaryColor,
    required this.secondaryColor,
  });

  final VoiceAssistantPhase phase;
  final double ambientProgress;
  final double burstProgress;
  final double soundLevel;
  final Color primaryColor;
  final Color secondaryColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = size.width * 0.29;
    final angle = ambientProgress * 2 * math.pi;

    // 1. Ambient outer aura
    final breath = 0.5 + 0.5 * math.sin(angle);
    final audioBoost = phase == VoiceAssistantPhase.activeListening
        ? soundLevel * 22.0
        : (phase == VoiceAssistantPhase.speaking
              ? breath * 12.0
              : breath * 6.0);

    final auraRadius = baseRadius + 16 + audioBoost;
    final auraPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          primaryColor.withValues(
            alpha: phase == VoiceAssistantPhase.idle ? 0.10 : 0.28,
          ),
          secondaryColor.withValues(alpha: 0.12),
          Colors.transparent,
        ],
        stops: const [0.25, 0.65, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: auraRadius));
    canvas.drawCircle(center, auraRadius, auraPaint);

    // 2. Wake-triggered ripple burst
    if (phase == VoiceAssistantPhase.wakeTriggered ||
        burstProgress > 0 && burstProgress < 1) {
      final rippleR = baseRadius + (burstProgress * 58);
      final rippleAlpha = (1.0 - burstProgress).clamp(0.0, 1.0) * 0.7;
      final ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = primaryColor.withValues(alpha: rippleAlpha);
      canvas.drawCircle(center, rippleR, ripplePaint);
    }

    // 3. Harmonic waveform ring when activeListening or speaking
    if (phase == VoiceAssistantPhase.activeListening ||
        phase == VoiceAssistantPhase.speaking) {
      const waveCount = 2;
      for (var w = 0; w < waveCount; w++) {
        final path = Path();
        final phaseShift = angle + (w * math.pi * 0.7);
        final amp = phase == VoiceAssistantPhase.activeListening
            ? (4.0 + soundLevel * 16.0)
            : (4.0 + 6.0 * math.sin(angle * 2 + w).abs());
        const segments = 72;
        for (var i = 0; i <= segments; i++) {
          final theta = (i / segments) * 2 * math.pi;
          final modulation = math.sin(theta * (4 + w * 2) + phaseShift) * amp;
          final r = baseRadius + 6 + (w * 7) + modulation;
          final pt = Offset(
            center.dx + r * math.cos(theta),
            center.dy + r * math.sin(theta),
          );
          if (i == 0) {
            path.moveTo(pt.dx, pt.dy);
          } else {
            path.lineTo(pt.dx, pt.dy);
          }
        }
        path.close();
        final wavePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w == 0 ? 2.0 : 1.3
          ..color = (w == 0 ? primaryColor : secondaryColor).withValues(
            alpha: w == 0 ? 0.75 : 0.45,
          );
        canvas.drawPath(path, wavePaint);
      }
    }

    // 4. Shimmering neural arc when thinking
    if (phase == VoiceAssistantPhase.thinking) {
      final rect = Rect.fromCircle(center: center, radius: baseRadius + 10);
      final arcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3.2
        ..shader = SweepGradient(
          transform: GradientRotation(angle * 2),
          colors: [
            Colors.transparent,
            primaryColor,
            secondaryColor,
            Colors.transparent,
          ],
          stops: const [0.0, 0.35, 0.7, 1.0],
        ).createShader(rect);
      canvas.drawArc(rect, 0, 2 * math.pi, false, arcPaint);
    }

    // 5. Passive breathing ring
    if (phase == VoiceAssistantPhase.passiveListening) {
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = primaryColor.withValues(alpha: 0.25 + breath * 0.35);
      canvas.drawCircle(center, baseRadius + 4 + breath * 5, ringPaint);
    }

    // 6. Core glass sphere gradient
    final coreRadius = baseRadius + (soundLevel * 5.0);
    final corePaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.35),
        colors: [
          secondaryColor.withValues(alpha: 0.45),
          primaryColor.withValues(alpha: 0.24),
          AppTheme.obsidianElevated.withValues(alpha: 0.92),
        ],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: coreRadius));
    canvas.drawCircle(center, coreRadius, corePaint);

    // Subtle specular rim
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = primaryColor.withValues(alpha: 0.42);
    canvas.drawCircle(center, coreRadius, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _VoiceOrbPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.ambientProgress != ambientProgress ||
        oldDelegate.burstProgress != burstProgress ||
        oldDelegate.soundLevel != soundLevel ||
        oldDelegate.primaryColor != primaryColor;
  }
}
