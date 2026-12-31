// 展示当前会话的原生卡规则通知，保持会话切换后的提示隔离。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

class NativeCardRuleNotices extends StatelessWidget {
  const NativeCardRuleNotices({
    super.key,
    required this.model,
    required this.child,
  });

  final ChatViewModel model;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<String>>(
    valueListenable: model.nativeRuleNotices,
    builder: (context, notices, child) => Stack(
      children: [
        child!,
        if (notices.isNotEmpty &&
            model.nativeRuleNoticeSessionId == model.sessionId)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 16,
            right: 16,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              child: Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(notices.join(' · ')),
                ),
              ),
            ),
          ),
      ],
    ),
    child: child,
  );
}
