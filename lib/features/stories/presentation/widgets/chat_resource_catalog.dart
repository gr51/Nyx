// 为会话资源界面读取本地目录，统一提供空目录、读取失败与重试状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

class ChatResourceCatalog extends StatefulWidget {
  const ChatResourceCatalog({
    super.key,
    required this.repository,
    required this.builder,
  });

  final ResourceCatalogRepository? repository;
  final Widget Function(BuildContext, ResourceCatalogSnapshot?) builder;

  @override
  State<ChatResourceCatalog> createState() => _ChatResourceCatalogState();
}

class _ChatResourceCatalogState extends State<ChatResourceCatalog> {
  late Future<ResourceCatalogSnapshot>? _load = widget.repository?.load();

  @override
  void didUpdateWidget(ChatResourceCatalog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _load = widget.repository?.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    if (widget.repository == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(s.text('资源目录未连接', 'Resource catalog disconnected')),
          ),
          widget.builder(context, null),
        ],
      );
    }
    return FutureBuilder<ResourceCatalogSnapshot>(
      future: _load,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.text('无法读取资源目录', 'Could not load resource catalog')),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => setState(() {
                    _load = widget.repository!.load();
                  }),
                  child: Text(s.text('重新读取', 'Reload')),
                ),
                widget.builder(context, null),
              ],
            ),
          );
        }
        return widget.builder(context, snapshot.data!);
      },
    );
  }
}
