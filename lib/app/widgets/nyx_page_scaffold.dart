// 为二级功能页面提供统一标题栏、操作区与安全区域骨架。
import 'package:material_ui/material_ui.dart';

/// Shared chrome for feature pages pushed from the app's root destinations.
class NyxPageScaffold extends StatelessWidget {
  const NyxPageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.floatingActionButton,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: SafeArea(top: false, child: body),
      floatingActionButton: floatingActionButton,
    );
  }
}
