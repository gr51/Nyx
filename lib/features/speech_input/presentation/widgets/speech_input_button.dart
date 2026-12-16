// 输入框右侧的麦克风按钮：仅在已下载离线语音包时显示；录音时呈现类微信脉冲波纹与声浪动画。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../data/services/offline_speech_model_store.dart';
import '../../domain/services/speech_recognizer.dart';
import '../view_models/speech_input_controller.dart';
import 'speech_input_scope.dart';

class SpeechInputButton extends StatefulWidget {
  const SpeechInputButton({
    super.key,
    required this.controller,
    this.enabled = true,
    this.size = 36,
  });

  /// 识别结果写入的草稿。
  final TextEditingController controller;
  final bool enabled;
  final double size;

  @override
  State<SpeechInputButton> createState() => _SpeechInputButtonState();
}

class _SpeechInputButtonState extends State<SpeechInputButton>
    with SingleTickerProviderStateMixin {
  SpeechInputController? _speech;
  final _modelStore = OfflineSpeechModelStore.instance;
  late final AnimationController _waveController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  static String _message(NyxStrings s, SpeechInputFailure failure) =>
      switch (failure) {
        SpeechInputFailure.permissionDenied => s.speechFailurePermissionDenied,
        SpeechInputFailure.unavailable => s.speechFailureUnavailable,
        SpeechInputFailure.modelMissing => s.speechFailureModelMissing,
        SpeechInputFailure.network => s.speechFailureNetwork,
        SpeechInputFailure.busy => s.speechFailureBusy,
        SpeechInputFailure.noSpeech => s.speechFailureNoSpeech,
        SpeechInputFailure.failed => s.speechFailureFailed,
      };

  @override
  void initState() {
    super.initState();
    _modelStore.addListener(_onModelStoreChanged);
    if (!_modelStore.loaded) {
      _modelStore.refresh();
    }
  }

  void _onModelStoreChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speech = SpeechInputScope.maybeOf(context);
  }

  @override
  void didUpdateWidget(SpeechInputButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _speech?.release(oldWidget.controller);
    } else if (oldWidget.enabled && !widget.enabled) {
      // 输入被禁用（如开始生成）时结束收音，已识别内容保留在草稿中。
      if (_speech?.isListeningTo(widget.controller) ?? false) _speech?.stop();
    }
  }

  @override
  void dispose() {
    _modelStore.removeListener(_onModelStoreChanged);
    _waveController.dispose();
    _speech?.release(widget.controller);
    super.dispose();
  }

  void _toggle() {
    _speech?.toggle(
      widget.controller,
      onFailure: (failure) {
        if (mounted) {
          showNyxNotice(
            context,
            _message(NyxStrings.of(context), failure),
            isError: true,
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final speech = _speech;
    if (speech == null) return const SizedBox.shrink();
    // 仅在已下载离线语音包时显示麦克风按钮。
    if (!_modelStore.loaded || _modelStore.activeModel == null) {
      return const SizedBox.shrink();
    }
    final s = NyxStrings.of(context);
    final colors = Theme.of(context).colorScheme;
    final listening = speech.isListeningTo(widget.controller);
    final preparing = listening && speech.status == SpeechInputStatus.preparing;
    if (listening && !preparing) {
      if (!_waveController.isAnimating) {
        _waveController.repeat();
      }
    } else if (_waveController.isAnimating) {
      _waveController.stop();
      _waveController.reset();
    }
    final blocked = speech.blocked != null;
    final onPressed = !widget.enabled || speech.unavailable ? null : _toggle;
    final String tooltip;
    if (listening) {
      tooltip = s.speechInputStopTooltip;
    } else if (speech.unavailable) {
      tooltip = s.speechInputUnavailableTooltip;
    } else if (blocked) {
      tooltip = s.speechInputPermissionTooltip;
    } else {
      tooltip = s.speechInputTooltip;
    }
    final muted = colors.onSurfaceVariant.withValues(alpha: 0.55);
    return Semantics(
      toggled: listening,
      liveRegion: true,
      child: Tooltip(
        message: tooltip,
        child: AnimatedBuilder(
          animation: _waveController,
          builder: (context, _) {
            final t = _waveController.value;
            return SizedBox(
              width: widget.size,
              height: widget.size,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  if (listening && !preparing)
                    IgnorePointer(
                      child: Container(
                        width: widget.size + 14 * t,
                        height: widget.size + 14 * t,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.primary.withValues(
                            alpha: (1 - t) * 0.28,
                          ),
                        ),
                      ),
                    ),
                  Material(
                    color: listening
                        ? colors.primary
                        : Colors.transparent,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onPressed,
                      customBorder: const CircleBorder(),
                      child: SizedBox.square(
                        dimension: widget.size,
                        child: Center(
                          child: preparing
                              ? SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onPrimary,
                                  ),
                                )
                              : listening
                              ? _VoiceWaveBars(
                                  phase: t,
                                  color: colors.onPrimary,
                                )
                              : Icon(
                                  blocked
                                      ? Icons.mic_off_rounded
                                      : Icons.mic_none_rounded,
                                  size: 19,
                                  color: onPressed == null
                                      ? muted
                                      : (blocked
                                            ? muted
                                            : colors.onSurfaceVariant),
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _VoiceWaveBars extends StatelessWidget {
  const _VoiceWaveBars({required this.phase, required this.color});

  final double phase;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final angle = phase * math.pi * 2;
    final h1 = 6 + 7 * (0.5 + 0.5 * math.sin(angle));
    final h2 = 8 + 8 * (0.5 + 0.5 * math.sin(angle + 1.4));
    final h3 = 6 + 7 * (0.5 + 0.5 * math.sin(angle + 2.8));
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: 2.5,
      children: [
        _bar(h1),
        _bar(h2),
        _bar(h3),
      ],
    );
  }

  Widget _bar(double height) => Container(
    width: 2.5,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}
