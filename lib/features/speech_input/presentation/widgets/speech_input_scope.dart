// 在应用根部持有唯一的语音输入控制器，向各输入框提供识别状态与开始、停止入口。
import 'package:material_ui/material_ui.dart';

import '../../data/services/hybrid_speech_recognizer.dart';
import '../../domain/services/speech_recognizer.dart';
import '../view_models/speech_input_controller.dart';

/// 未挂载本宿主时输入框不显示麦克风按钮。
class SpeechInputHost extends StatefulWidget {
  const SpeechInputHost({super.key, this.recognizer, required this.child});

  /// 为空时优先使用已启用的离线语音包，否则回退到系统识别服务。
  final SpeechRecognizer? recognizer;
  final Widget child;

  @override
  State<SpeechInputHost> createState() => _SpeechInputHostState();
}

class _SpeechInputHostState extends State<SpeechInputHost> {
  late final _controller = SpeechInputController(
    widget.recognizer ?? HybridSpeechRecognizer(),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _SpeechInputScope(controller: _controller, child: widget.child);
}

class _SpeechInputScope extends InheritedNotifier<SpeechInputController> {
  const _SpeechInputScope({
    required SpeechInputController controller,
    required super.child,
  }) : super(notifier: controller);
}

abstract final class SpeechInputScope {
  /// 订阅识别状态，状态变化时重建调用方。
  static SpeechInputController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SpeechInputScope>()?.notifier;
}
