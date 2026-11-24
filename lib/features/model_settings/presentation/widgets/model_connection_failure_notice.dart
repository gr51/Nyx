// 仅在连接操作失败时呈现可访问提示，正常状态不占布局空间。
import 'package:material_ui/material_ui.dart';

class ModelConnectionFailureNotice extends StatelessWidget {
  const ModelConnectionFailureNotice({super.key, required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    child: message == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              message!,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
  );
}
