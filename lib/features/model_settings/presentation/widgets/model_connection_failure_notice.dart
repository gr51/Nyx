// 仅在连接操作失败时呈现可访问提示，正常状态不占布局空间。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

class ModelConnectionFailureNotice extends StatelessWidget {
  const ModelConnectionFailureNotice({super.key, required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) => message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NyxStatusBanner(message: message!),
        );
}
