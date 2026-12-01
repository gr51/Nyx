// 小手机全屏页：由会话层全屏入口推入，宿主提供标题栏，本页铺满剩余空间展示手机外壳。
import 'package:material_ui/material_ui.dart';

import '../view_models/phone_view_model.dart';
import '../widgets/phone_shell.dart';

class PhonePage extends StatefulWidget {
  const PhonePage({super.key, required this.create});

  final PhoneViewModel Function() create;

  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  late final PhoneViewModel _model = widget.create();

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhoneShell(
    model: _model,
    onClose: () => Navigator.maybePop(context),
  );
}
