// 小手机浮动入口：收起时为带未读角标的小条，展开后为固定尺寸的手机外壳；位于聊天顶部，不覆盖输入栏。
import 'package:material_ui/material_ui.dart';

import '../view_models/phone_view_model.dart';
import 'phone_shell.dart';
import 'phone_style.dart';

class PhoneFloatingEntry extends StatefulWidget {
  const PhoneFloatingEntry({super.key, required this.create});

  /// 每次挂载创建独立的界面状态，卸载时释放。
  final PhoneViewModel Function() create;

  @override
  State<PhoneFloatingEntry> createState() => _PhoneFloatingEntryState();
}

class _PhoneFloatingEntryState extends State<PhoneFloatingEntry> {
  late final PhoneViewModel _model = widget.create();
  bool _collapsed = false;

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  void _setCollapsed(bool value) {
    if (value) _model.closeThread();
    setState(() => _collapsed = value);
  }

  @override
  Widget build(BuildContext context) {
    if (_collapsed) return _CollapsedPill(model: _model, onExpand: () => _setCollapsed(false));
    final size = MediaQuery.sizeOf(context);
    // 宿主浮层最高为屏幕一半（120–480），扣除宿主内边距后固定外壳高度。
    final height = (size.height * 0.5).clamp(120.0, 480.0) - 24;
    final width = ((size.width - 16).clamp(160.0, 360.0) - 24).clamp(136.0, 336.0);
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: PhoneShell(model: _model, onClose: () => _setCollapsed(true), closeLabel: '收起小手机'),
      ),
    );
  }
}

class _CollapsedPill extends StatelessWidget {
  const _CollapsedPill({required this.model, required this.onExpand});

  final PhoneViewModel model;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final palette = PhonePalette.of(context, model.config);
      final unread = model.unread;
      return Semantics(
        button: true,
        label: unread > 0 ? '展开${model.config.title}，$unread 条未读' : '展开${model.config.title}',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onExpand,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Badge(
                    isLabelVisible: unread > 0,
                    label: Text(unread > 99 ? '99+' : '$unread'),
                    child: Icon(Icons.smartphone, color: palette.accent),
                  ),
                  Text(model.config.title, style: TextStyle(color: palette.tokens.text)),
                  Icon(Icons.expand_more, color: palette.tokens.muted),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
