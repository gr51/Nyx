// 提供导入弹层的自适应滚动布局、固定操作区及键盘和安全区避让。
import 'package:material_ui/material_ui.dart';

class SmartImportLayout extends StatelessWidget {
  const SmartImportLayout({super.key, required this.children, this.footer});

  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final margin = constraints.maxWidth < 360 ? 20.0 : 28.0;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(margin, 12, margin, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
                if (footer case final actions?)
                  Padding(
                    padding: EdgeInsets.fromLTRB(margin, 8, margin, 12),
                    child: actions,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
