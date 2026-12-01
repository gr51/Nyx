// 输入框右侧的麦克风按钮：点按开始或停止语音识别，识别中高亮并更新读屏文案，失败时给出一行提示。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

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

class _SpeechInputButtonState extends State<SpeechInputButton> {
  SpeechInputController? _speech;

  static String _message(SpeechInputFailure failure) => switch (failure) {
    SpeechInputFailure.permissionDenied => '未获得麦克风权限，请在系统设置中允许后重试',
    SpeechInputFailure.unavailable => '此设备没有可用的系统语音识别服务',
    SpeechInputFailure.network => '语音识别需要网络，请检查网络后重试',
    SpeechInputFailure.busy => '语音识别正被占用，请稍后重试',
    SpeechInputFailure.noSpeech => '没有识别到语音',
    SpeechInputFailure.failed => '语音识别失败，请重试',
  };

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
    _speech?.release(widget.controller);
    super.dispose();
  }

  void _toggle() {
    _speech?.toggle(
      widget.controller,
      onFailure: (failure) {
        if (mounted) showNyxNotice(context, _message(failure), isError: true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final speech = _speech;
    if (speech == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final listening = speech.isListeningTo(widget.controller);
    final preparing = listening && speech.status == SpeechInputStatus.preparing;
    final blocked = speech.blocked != null;
    // 设备不支持时彻底禁用；权限被拒时置灰但保留点按，便于授权后重试。
    final onPressed = !widget.enabled || speech.unavailable ? null : _toggle;
    final String tooltip;
    if (listening) {
      tooltip = '停止语音输入';
    } else if (speech.unavailable) {
      tooltip = '语音输入（设备不支持）';
    } else if (blocked) {
      tooltip = '语音输入（需要麦克风权限）';
    } else {
      tooltip = '语音输入';
    }
    final muted = colors.onSurfaceVariant.withValues(alpha: 0.55);
    return Semantics(
      toggled: listening,
      liveRegion: true,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        isSelected: listening,
        constraints: BoxConstraints.tightFor(
          width: widget.size,
          height: widget.size,
        ),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          fixedSize: Size.square(widget.size),
          minimumSize: Size.square(widget.size),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: listening
              ? colors.errorContainer
              : Colors.transparent,
          foregroundColor: listening
              ? colors.onErrorContainer
              : (blocked ? muted : colors.onSurfaceVariant),
          disabledBackgroundColor: Colors.transparent,
          disabledForegroundColor: muted,
          shape: const CircleBorder(),
        ),
        icon: preparing
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.onErrorContainer,
                ),
              )
            : Icon(
                listening
                    ? Icons.stop_circle_outlined
                    : (blocked
                          ? Icons.mic_off_rounded
                          : Icons.mic_none_rounded),
                size: 19,
              ),
      ),
    );
  }
}
