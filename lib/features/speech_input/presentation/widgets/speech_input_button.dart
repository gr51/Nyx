// 输入框右侧的麦克风按钮：仅在已下载离线语音包时显示；采用长按说话、上滑取消、松开确认交互。
import 'dart:async';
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
  static const _cancelDragDistance = 64.0;

  SpeechInputController? _speech;
  final _modelStore = OfflineSpeechModelStore.instance;
  late final AnimationController _waveController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  OverlayEntry? _hudOverlay;
  bool _pressing = false;
  bool _cancelPending = false;
  bool _speaking = false;
  String _lastDraftSnapshot = '';
  Timer? _speakingQuietTimer;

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
    widget.controller.addListener(_onDraftChanged);
    _lastDraftSnapshot = widget.controller.text;
    if (!_modelStore.loaded) {
      _modelStore.refresh();
    }
  }

  void _onModelStoreChanged() {
    if (mounted) setState(() {});
  }

  void _onDraftChanged() {
    final current = widget.controller.text;
    if (current == _lastDraftSnapshot) return;
    _lastDraftSnapshot = current;
    if (!_pressing) return;
    _speakingQuietTimer?.cancel();
    if (!_speaking) {
      _speaking = true;
      if (!_waveController.isAnimating) _waveController.repeat();
      _hudOverlay?.markNeedsBuild();
      if (mounted) setState(() {});
    }
    _speakingQuietTimer = Timer(const Duration(milliseconds: 650), () {
      if (!mounted) return;
      _speaking = false;
      if (_waveController.isAnimating) {
        _waveController.stop();
        _waveController.reset();
      }
      _hudOverlay?.markNeedsBuild();
      setState(() {});
    });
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
      oldWidget.controller.removeListener(_onDraftChanged);
      widget.controller.addListener(_onDraftChanged);
      _lastDraftSnapshot = widget.controller.text;
      _speech?.release(oldWidget.controller);
      _finishOverlay();
    } else if (oldWidget.enabled && !widget.enabled) {
      if (_speech?.isListeningTo(widget.controller) ?? false) {
        unawaited(_speech?.stop());
      }
      _finishOverlay();
    }
  }

  @override
  void dispose() {
    _speakingQuietTimer?.cancel();
    _removeOverlay();
    widget.controller.removeListener(_onDraftChanged);
    _modelStore.removeListener(_onModelStoreChanged);
    _waveController.dispose();
    _speech?.release(widget.controller);
    super.dispose();
  }

  void _showOverlay() {
    _removeOverlay();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _hudOverlay = OverlayEntry(
      builder: (context) {
        final s = NyxStrings.of(context);
        final colors = Theme.of(context).colorScheme;
        final cancel = _cancelPending;
        return IgnorePointer(
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 176,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 18,
                ),
                decoration: BoxDecoration(
                  color: cancel
                      ? colors.errorContainer.withValues(alpha: 0.94)
                      : const Color(0xCC1E1F24),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 36,
                      child: Center(
                        child: cancel
                            ? Icon(
                                Icons.undo_rounded,
                                size: 28,
                                color: colors.onErrorContainer,
                              )
                            : AnimatedBuilder(
                                animation: _waveController,
                                builder: (_, _) => _VoiceWaveBars(
                                  phase: _waveController.value,
                                  active: _speaking,
                                  color: Colors.white,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      cancel
                          ? s.text('松开手指，取消输入', 'Release to cancel')
                          : s.text('松开确认，上滑取消', 'Release to confirm · Slide up to cancel'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: cancel
                            ? colors.onErrorContainer
                            : Colors.white.withValues(alpha: 0.92),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_hudOverlay!);
  }

  void _removeOverlay() {
    _hudOverlay?.remove();
    _hudOverlay = null;
  }

  void _finishOverlay() {
    _speakingQuietTimer?.cancel();
    _pressing = false;
    _cancelPending = false;
    _speaking = false;
    if (_waveController.isAnimating) {
      _waveController.stop();
      _waveController.reset();
    }
    _removeOverlay();
  }

  void _onLongPressStart(LongPressStartDetails _) {
    final speech = _speech;
    if (speech == null || !widget.enabled || speech.unavailable) return;
    _pressing = true;
    _cancelPending = false;
    _speaking = false;
    _lastDraftSnapshot = widget.controller.text;
    _showOverlay();
    setState(() {});
    unawaited(
      speech.startListening(
        widget.controller,
        onFailure: (failure) {
          if (!mounted) return;
          _finishOverlay();
          setState(() {});
          showNyxNotice(
            context,
            _message(NyxStrings.of(context), failure),
            isError: true,
          );
        },
      ),
    );
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_pressing) return;
    final shouldCancel = details.localOffsetFromOrigin.dy < -_cancelDragDistance;
    if (shouldCancel != _cancelPending) {
      _cancelPending = shouldCancel;
      _hudOverlay?.markNeedsBuild();
      setState(() {});
    }
  }

  void _onLongPressEnd(LongPressEndDetails _) {
    if (!_pressing) return;
    final cancel = _cancelPending;
    _finishOverlay();
    setState(() {});
    if (cancel) {
      unawaited(_speech?.cancel());
    } else {
      unawaited(_speech?.stop());
    }
  }

  void _onLongPressCancel() {
    if (!_pressing) return;
    _finishOverlay();
    setState(() {});
    unawaited(_speech?.cancel());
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
    final listening = _pressing || speech.isListeningTo(widget.controller);
    final preparing = listening && speech.status == SpeechInputStatus.preparing;
    final blocked = speech.blocked != null;
    final enabled = widget.enabled && !speech.unavailable;
    final String tooltip;
    if (listening) {
      tooltip = s.text('松开确认，上滑取消', 'Release to confirm, slide up to cancel');
    } else if (speech.unavailable) {
      tooltip = s.speechInputUnavailableTooltip;
    } else if (blocked) {
      tooltip = s.speechInputPermissionTooltip;
    } else {
      tooltip = s.text('按住说话，上滑取消', 'Hold to speak, slide up to cancel');
    }
    final muted = colors.onSurfaceVariant.withValues(alpha: 0.55);
    return Semantics(
      toggled: listening,
      liveRegion: true,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () => showNyxNotice(
                  context,
                  s.text('请按住说话，上滑取消', 'Hold to speak, slide up to cancel'),
                )
              : null,
          onLongPressStart: enabled ? _onLongPressStart : null,
          onLongPressMoveUpdate: enabled ? _onLongPressMoveUpdate : null,
          onLongPressEnd: enabled ? _onLongPressEnd : null,
          onLongPressCancel: enabled ? _onLongPressCancel : null,
          child: SizedBox.square(
            dimension: widget.size,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _cancelPending
                    ? colors.error
                    : listening
                    ? colors.primary
                    : Colors.transparent,
              ),
              child: Center(
                child: preparing
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onPrimary,
                        ),
                      )
                    : Icon(
                        listening
                            ? Icons.mic_rounded
                            : (blocked
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_none_rounded),
                        size: 19,
                        color: !enabled
                            ? muted
                            : listening
                            ? (_cancelPending
                                  ? colors.onError
                                  : colors.onPrimary)
                            : (blocked ? muted : colors.onSurfaceVariant),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VoiceWaveBars extends StatelessWidget {
  const _VoiceWaveBars({
    required this.phase,
    required this.active,
    required this.color,
  });

  final double phase;
  final bool active;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final angle = phase * math.pi * 2;
    final heights = active
        ? <double>[
            8 + 10 * (0.5 + 0.5 * math.sin(angle)),
            10 + 16 * (0.5 + 0.5 * math.sin(angle + 1.1)),
            12 + 18 * (0.5 + 0.5 * math.sin(angle + 2.2)),
            10 + 16 * (0.5 + 0.5 * math.sin(angle + 3.3)),
            8 + 10 * (0.5 + 0.5 * math.sin(angle + 4.4)),
          ]
        : const <double>[5, 5, 5, 5, 5];
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: 4,
      children: [
        for (final h in heights)
          AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            width: 3.5,
            height: h,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}
