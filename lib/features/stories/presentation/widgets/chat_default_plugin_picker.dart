// 为新会话显式选择默认插件，依赖一并勾选且不静默截断授权数量。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/services/chat_plugin_authorization.dart';

class ChatDefaultPluginPicker extends StatefulWidget {
  const ChatDefaultPluginPicker({super.key, required this.installations});

  final List<PluginInstallation> installations;

  @override
  State<ChatDefaultPluginPicker> createState() => _ChatDefaultPluginPickerState();
}

class _ChatDefaultPluginPickerState extends State<ChatDefaultPluginPicker> {
  final _selected = <String>{};
  late final _byId = {
    for (final item in widget.installations) item.manifest.id: item,
  };
  late final _dependencies = {
    for (final item in widget.installations)
      item.manifest.id: installationDependencyIds(item.manifest.contributions),
  };
  late final _available = ChatPluginAuthorization.resolve(
    grants: widget.installations.map(ChatPluginAuthorization.grantFor),
    installed: widget.installations,
    enabled: widget.installations,
    retained: {
      for (final item in widget.installations)
        item.manifest.id: {item.digest: item},
    },
  ).grants.map((grant) => grant.id).toSet();
  String? _error;

  Set<String> _withDependencies(String id) {
    final result = <String>{};
    void visit(String current) {
      if (!result.add(current)) return;
      for (final dependency in _dependencies[current] ?? const <String>[]) {
        visit(dependency);
      }
    }

    visit(id);
    return result;
  }

  void _toggle(String id, bool enabled) {
    final next = {..._selected};
    if (enabled) {
      next.addAll(_withDependencies(id));
      if (next.length > ChatPluginGrant.maxPerSession) {
        setState(() {
          _error = NyxStrings.tr(
            context,
            '含依赖最多选择 ${ChatPluginGrant.maxPerSession} 个插件',
            'Select up to ${ChatPluginGrant.maxPerSession} plugins (including dependencies)',
          );
        });
        return;
      }
    } else {
      next.remove(id);
      next.removeAll(dependentPlugins(id, _dependencies));
    }
    setState(() {
      _selected
        ..clear()
        ..addAll(next);
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('选择本次会话插件', 'Select session plugins')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.text(
                '已选 ${_selected.length} / ${ChatPluginGrant.maxPerSession}（含依赖）',
                'Selected ${_selected.length} / ${ChatPluginGrant.maxPerSession} (with dependencies)',
              ),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in widget.installations)
                      CheckboxListTile(
                        key: ValueKey('chat-default-plugin-${item.manifest.id}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.manifest.name),
                        subtitle: Text(
                          !_available.contains(item.manifest.id)
                              ? s.text(
                                  '依赖缺失或存在循环，无法启用',
                                  'Missing or circular dependencies',
                                )
                              : _dependencies[item.manifest.id]!.isEmpty
                              ? item.manifest.version
                              : s.text(
                                  '同时启用：${_withDependencies(item.manifest.id).where((id) => id != item.manifest.id).map((id) => _byId[id]?.manifest.name ?? id).join('、')}',
                                  'Also enables: ${_withDependencies(item.manifest.id).where((id) => id != item.manifest.id).map((id) => _byId[id]?.manifest.name ?? id).join(', ')}',
                                ),
                        ),
                        value: _selected.contains(item.manifest.id),
                        onChanged: _available.contains(item.manifest.id)
                            ? (value) => _toggle(item.manifest.id, value == true)
                            : null,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).pop([
            for (final item in widget.installations)
              if (_selected.contains(item.manifest.id))
                ChatPluginAuthorization.grantFor(item),
          ]),
          child: Text(s.text('继续', 'Continue')),
        ),
      ],
    );
  }
}
