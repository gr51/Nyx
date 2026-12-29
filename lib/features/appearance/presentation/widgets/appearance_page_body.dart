// 为外观设置内容提供统一的滚动容器、吸顶预览外壳、最大宽度与纵向间距。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class AppearancePageBody extends StatelessWidget {
  const AppearancePageBody({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      34 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: children,
        ),
      ),
    ),
  );
}

/// 顶部固定实时预览、下方独立滚动控制区的外观布局；矮屏自动降级为整体滚动。
class AppearanceStickyPreviewLayout extends StatelessWidget {
  const AppearanceStickyPreviewLayout({
    super.key,
    required this.preview,
    this.headerExtra,
    required this.children,
  });

  final Widget preview;
  final Widget? headerExtra;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final bottomPad = 28 + MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 420) {
          return AppearancePageBody(
            children: [preview, ?headerExtra, ...children],
          );
        }
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.55,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Material(
                  color: nyx.bg,
                  child: SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            spacing: 10,
                            children: [preview, ?headerExtra],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.6,
              color: nyx.border.withValues(alpha: 0.6),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 14,
                      children: children,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
